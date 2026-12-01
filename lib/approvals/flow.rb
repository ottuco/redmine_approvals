# frozen_string_literal: true

module Approvals
  # Every approval action on one issue, done by one user. Each method returns the
  # round and raises Denied (message is shown to the user) on permission or state errors.
  class Flow
    class Denied < StandardError; end

    attr_reader :issue, :user

    # People who can be picked as approvers: active project members who may act on approvals
    # (:view_approvals opens the panel and every action) and, when there is an issue (saved or
    # still on the new-ticket form), who can see it (private issues, "own issues" roles). One SQL
    # finds the members whose roles have the permission.
    def self.candidates(project, issue = nil)
      return [] unless project&.allows_to?(:view_approvals)

      role_ids = Role.givable.select { |r| r.has_permission?(:view_approvals) }.map(&:id)
      members = Member.joins(:member_roles).where(project_id: project.id, member_roles: { role_id: role_ids })
      users = project.users.where(admin: true).or(project.users.where(id: members.select(:user_id))).to_a
      users.select! { |u| issue.visible?(u) } if issue
      users.sort_by(&:name)
    end

    # What the edit form was drawn from: the latest round and its state. A form sends it back
    # as issue[approval_seen]; when the round has moved on since, the form's switch is stale.
    # ("none" is no token: Redmine turns that value into a blank.)
    def self.seen(round)
      round ? "#{round.id}-#{round.state}" : '0'
    end

    # Display name for journals and the panel; rounds outlive deleted users.
    def self.name_of(user)
      user ? user.name : I18n.t(:label_approvals_removed_user)
    end

    # "A, B": the names of users (nil: a deleted user) for the panel, the list column and the lock message.
    def self.names_of(users)
      users.map { |u| name_of(u) }.join(', ')
    end

    def initialize(issue, user)
      @issue = issue
      @user = user
      @events = []
    end

    # Computed once per Flow (a page asks several times).
    def candidates
      @candidates ||= self.class.candidates(issue.project, issue)
    end

    # Candidates named by ids, in the given order. Drops duplicates, blanks, groups, locked
    # users and anyone who cannot act on or see the issue; ids may come from any input.
    def pick(ids)
      ids = ids.is_a?(Array) ? ids : [ids]
      ids = ids.select { |i| i.is_a?(Integer) || i.is_a?(String) }.map(&:to_i).select(&:positive?).uniq
      allowed = candidates.index_by(&:id)
      ids.filter_map { |id| allowed[id] }
    end

    # Candidates who are not in the round (replaced rows do not count): who a swap or "next
    # approver" can bring in.
    def newcomers(round)
      in_round = round.approvers.reject { |a| a.state == 'replaced' }.map(&:user_id)
      candidates.reject { |u| in_round.include?(u.id) }
    end

    def can_request?
      user.allowed_to?(:request_approvals, issue.project)
    end

    def can_view?
      user.allowed_to?(:view_approvals, issue.project)
    end

    def requester?(round)
      round.present? && round.requester_id == user.id
    end

    # The viewer's own undecided row in an active round: only its owner approves or rejects it.
    def pending_row(round)
      return nil unless active? && round&.state == 'pending'

      round.approvers.detect { |a| a.user_id == user.id && a.state == 'pending' }
    end

    # The requester or any (not replaced) approver of an active round.
    def can_swap?(round)
      return false unless active? && round&.state == 'pending'

      requester?(round) || round.approvers.any? { |a| a.user_id == user.id && a.state != 'replaced' }
    end

    # Change order: one at a time, with at least two people still waiting; the requester, any
    # approver of the round who is not replaced, or a project manager.
    def can_reorder?(round)
      return false unless active? && round&.state == 'pending' && !round.parallel?
      return false if round.approvers.count { |a| a.state == 'pending' } < 2

      can_swap?(round) || user.allowed_to?(:manage_approvals, issue.project)
    end

    # The one rule for a first ask: before any round, or after one was cancelled. Used by the
    # panel button and by #start. (After a rejection only the requester's "Ask again" opens
    # the next round; after an approval nothing does.)
    def can_ask?(round)
      active? && can_request? && (round.nil? || round.state == 'cancelled')
    end

    # Cancel: the requester or a project manager, while the round is pending.
    def can_cancel?(round)
      active? && round&.state == 'pending' && (requester?(round) || user.allowed_to?(:manage_approvals, issue.project))
    end

    # Remove one person: whoever may cancel, while two or more people are still waiting (taking
    # out the last one would approve the round by itself; that is what cancel is for).
    def can_remove?(round)
      can_cancel?(round) && round.approvers.count { |a| a.state == 'pending' } > 1
    end

    # After a rejection the requester (or anyone allowed to request) opens the next round.
    def can_ask_again?(round)
      active? && round&.state == 'rejected' && (requester?(round) || can_request?)
    end

    # Approvals are on for the project and the viewer may see them.
    def viewable?
      issue.project&.module_enabled?(:approvals) && can_view?
    end

    # The panel shows once a round exists or when the viewer can ask.
    def panel?(round)
      viewable? && (round.present? || can_request?)
    end

    def start(approver_ids)
      ensure_active!
      raise Denied, I18n.t(:error_approvals_not_allowed) unless can_request?

      latest = issue.approval_round
      raise Denied, I18n.t(:error_approvals_already_pending) if latest&.state == 'pending'
      raise Denied, I18n.t(:error_approvals_closed) unless can_ask?(latest)

      open_round!(latest, approver_ids).tap { notify! }
    end

    # Approve the viewer's own pending row, whoever the ticket is assigned to and whoever is first
    # in the list. next_id: one at a time, it names who is waited on next (a pending approver moves
    # up, a new person is appended); all at once, it can only add a new approver (everyone pending
    # is already asked). With nobody left pending the round completes.
    def approve(next_id: nil, assign_to_id: nil, note: nil)
      with_round do |round|
        row = pending_row!(round)
        chosen = round.parallel? ? choose_added(round, next_id) : choose_next(round, next_id)
        row.update!(state: 'approved', decided_at: Time.current)
        round.parallel? ? append_added(round, chosen) : place_next(round, chosen)
        if round.approvers.any? { |a| a.state == 'pending' }
          journal!(approved_text(round, note))
          emit(:approved_step, round)
          emit(:added, round, to: chosen) if round.parallel? && chosen
        else
          complete!(round, assign_to_id: assign_to_id, note: note)
        end
        round
      end
    end

    def reject(reason)
      with_round do |round|
        row = pending_row!(round)
        reason = reason.to_s.strip
        raise Denied, I18n.t(:error_approvals_reason_required) if reason.empty?

        row.update!(state: 'rejected', reason: reason, decided_at: Time.current)
        round.update!(state: 'rejected')
        journal!(I18n.t(:journal_approvals_rejected, name: self.class.name_of(user), reason: reason), notify: true)
        emit(:rejected, round)
        round
      end
    end

    # Round n+1 after a rejection, with the (edited) approver list.
    def ask_again(approver_ids)
      ensure_active!
      latest = issue.approval_round
      raise Denied, I18n.t(:error_approvals_not_allowed) unless latest && (requester?(latest) || can_request?)

      round = latest.with_lock do
        raise Denied, I18n.t(:error_approvals_closed) unless latest.state == 'rejected'

        open_round!(latest, approver_ids)
      end
      notify!
      round
    end

    # The requester or an approver replaces a pending approver; the new row keeps the position.
    def swap(old_id, new_id)
      with_round do |round|
        raise Denied, I18n.t(:error_approvals_not_allowed) unless can_swap?(round)

        old = round.approvers.detect { |a| a.state == 'pending' && a.user_id == id_of(old_id) }
        raise Denied, I18n.t(:error_approvals_swap_pending) unless old

        person = pick([id_of(new_id)]).first
        raise Denied, I18n.t(:error_approvals_bad_person) unless person
        raise Denied, I18n.t(:error_approvals_in_round) if active_row(round, person.id)

        fresh = round.approvers.create!(user: person, position: old.position)
        old.update!(state: 'replaced', replaced_by_id: fresh.id)
        journal!(I18n.t(:journal_approvals_swapped, old: self.class.name_of(old.user), new: self.class.name_of(person)))
        emit(:swapped, round, to: person)
        round
      end
    end

    # The requester or an approver adds someone to a pending round. All at once, they are asked
    # now; one at a time, they go last and are asked when their turn comes. The requester adding
    # themself is approved on the spot, as when they are in the list at the start.
    def add(person_id)
      with_round do |round|
        raise Denied, I18n.t(:error_approvals_not_allowed) unless can_swap?(round)

        person = pick([id_of(person_id)]).first
        raise Denied, I18n.t(:error_approvals_bad_person) unless person
        raise Denied, I18n.t(:error_approvals_in_round) if active_row(round, person.id)

        mine = person.id == user.id
        round.approvers.create!(user: person, position: round.approvers.map(&:position).max + 1,
                                state: mine ? 'approved' : 'pending', decided_at: (Time.current if mine))
        round.approvers.reset # before requester_line: its "(n of m)" must count the new row
        text = I18n.t(:journal_approvals_added, name: self.class.name_of(person))
        journal!(mine ? "#{text}\n#{requester_line(round)}" : text)
        emit(:added, round, to: person) if round.waiting_on_users.include?(person)
        round
      end
    end

    # New order for the people still waiting: their user ids, each exactly once (anything else means
    # the round changed since the box was drawn). Decided rows stay first; the new first person is
    # told when it is someone else than before.
    def reorder(ids)
      with_round do |round|
        raise Denied, I18n.t(:error_approvals_not_allowed) unless can_reorder?(round)

        pending = round.approvers.select { |a| a.state == 'pending' }
        wanted = ids.is_a?(Array) ? ids.map { |i| id_of(i) } : []
        raise Denied, I18n.t(:error_approvals_order_changed) unless wanted.sort == pending.map(&:user_id).sort
        next round if wanted == pending.map(&:user_id)

        first = round.waiting_on
        by_user = pending.index_by(&:user_id)
        decided = round.approvers.reject { |a| %w[pending replaced].include?(a.state) }
        renumber(decided + wanted.map { |id| by_user[id] })
        round.approvers.reset
        names = wanted.map { |id| self.class.name_of(by_user[id].user) }.join(' → ')
        journal!(I18n.t(:journal_approvals_reordered, names: names))
        emit(:reordered, round) unless round.waiting_on == first
        round
      end
    end

    # The requester or a manager takes a waiting person out of a pending round. The row is kept as
    # replaced, with nobody in its place. They are told if they are waited on now ("asked" is not
    # stored, so this is the nearest thing); one at a time, so is the person whose turn it becomes.
    def remove(person_id)
      with_round do |round|
        raise Denied, I18n.t(:error_approvals_not_allowed) unless can_cancel?(round)

        pending = round.approvers.select { |a| a.state == 'pending' }
        row = pending.detect { |a| a.user_id == id_of(person_id) }
        raise Denied, I18n.t(:error_approvals_remove_pending) unless row
        raise Denied, I18n.t(:error_approvals_last_waiting) if pending.size < 2

        waited_on = round.waiting_rows.include?(row)
        first = round.waiting_on
        row.update!(state: 'replaced')
        round.approvers.reset
        journal!(I18n.t(:journal_approvals_removed, name: self.class.name_of(row.user)))
        emit(:removed, round, to: row.user) if waited_on
        emit(:reordered, round) unless round.parallel? || round.waiting_on == first
        round
      end
    end

    # Whoever is waited on now is told, on top of Redmine's own mail.
    def cancel
      with_round do |round|
        raise Denied, I18n.t(:error_approvals_not_allowed) unless can_cancel?(round)

        round.update!(state: 'cancelled')
        journal!(I18n.t(:journal_approvals_cancelled), notify: true)
        emit(:cancelled, round)
        round
      end
    end

    # The single journal writer: a note, optionally with attribute changes. Changes are saved
    # with validation; if that fails the note is saved alone with the reason appended. The issue
    # may have been loaded before someone else saved it: on a stale save, reload and try once more.
    # notify: whether Redmine mails its normal "issue updated" for the journal. On for outcomes
    # (rejected, cancelled, final approval), off for the steps our own targeted mails already cover.
    def journal!(note, changes = {}, notify: false)
      write_journal(note, changes, notify)
    rescue ActiveRecord::StaleObjectError
      issue.reload
      write_journal(note, changes, notify)
    end

    private

    def write_journal(note, changes, notify)
      issue.clear_journal
      issue.init_journal(user, note).notify = notify
      if changes.empty?
        issue.save(validate: false)
      else
        issue.assign_attributes(changes)
        unless issue.save
          reason = issue.errors.full_messages.to_sentence
          issue.reload
          issue.clear_journal
          issue.init_journal(user, "#{note} (#{reason})").notify = notify
          issue.save(validate: false)
        end
      end
      issue.clear_journal
    end

    # Closed and archived projects are read-only: no approval write goes through.
    def active?
      issue.project.active?
    end

    def ensure_active!
      raise Denied, I18n.t(:error_approvals_project_closed) unless active?
    end

    # Creates round n+1 with one row per approver, in the given order. The requester's own
    # row is approved on the spot (and the history says so); with nobody left to wait for, the
    # round completes.
    # Callers check who may open a round (#start now; "Ask again" after a rejection later).
    def open_round!(latest, approver_ids)
      users = pick(approver_ids)
      raise Denied, I18n.t(:error_approvals_no_approvers) if users.empty?

      round = create_round(latest, users)
      return issue.approval_round unless round

      text = I18n.t(:journal_approvals_requested, names: self.class.names_of(users))
      pending = round.approvers.any? { |a| a.state == 'pending' }
      # With nobody left pending, complete! writes "Approved by" itself.
      text = "#{text}\n#{requester_line(round)}" if pending && round.approvers.any? { |a| a.user_id == user.id }
      journal!(text)
      emit(:requested, round)
      complete!(round) unless pending
      round
    end

    # nil when another request created the same round number first (unique index). The round
    # keeps the project's approval order as it is now, whatever the setting becomes later.
    def create_round(latest, users)
      mode = ApprovalProjectSetting.for(issue.project)&.approval_mode || 'sequential'
      ApprovalRound.transaction(requires_new: true) do
        round = ApprovalRound.create!(issue: issue, requester: user, number: (latest&.number || 0) + 1, mode: mode)
        users.each_with_index do |u, i|
          mine = u.id == user.id
          round.approvers.create!(user: u, position: i + 1, state: mine ? 'approved' : 'pending',
                                  decided_at: (Time.current if mine))
        end
        round
      end
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    # Marks the round approved first (so the status lock lifts), then moves the issue to the
    # project's approved status and assigns it, as far as the approver's workflow and the project allow.
    def complete!(round, assign_to_id: nil, note: nil)
      round.update!(state: 'approved')
      issue.reload # the lock was waited for: start from what is saved now
      text = approved_text(round, note)
      changes = {}
      target = ApprovalProjectSetting.for(issue.project)&.approved_status
      if target && target.id != issue.status_id
        if issue.new_statuses_allowed_to(user).include?(target)
          changes[:status_id] = target.id
        else
          text = "#{text}\n\n#{I18n.t(:journal_approvals_status_kept)}"
        end
      end
      assignee = assignable_user(assign_to_id)
      changes[:assigned_to_id] = assignee.id if assignee
      journal!(text, changes, notify: true)
      emit(:approved, round)
    end

    def assignable_user(id)
      id = id_of(id)
      id.positive? ? issue.assignable_users.detect { |u| u.id == id } : nil
    end

    # The history line for the requester's own row, approved on the spot.
    def requester_line(round)
      done, total = round.progress
      I18n.t(:journal_approvals_requester, name: self.class.name_of(user), done: done, total: total)
    end

    def approved_text(round, note)
      done, total = round.progress
      text = I18n.t(:journal_approvals_approved, name: self.class.name_of(user), done: done, total: total)
      note.to_s.strip.empty? ? text : "#{text}\n\n#{note.to_s.strip}"
    end

    # Runs the block with the latest round locked and re-read, only while it is pending.
    def with_round
      ensure_active!
      latest = issue.approval_round
      raise Denied, I18n.t(:error_approvals_none) unless latest

      result = latest.with_lock do
        raise Denied, I18n.t(:error_approvals_not_waiting) unless latest.state == 'pending'

        yield latest
      end
      notify!
      result
    end

    # Events are noted while the work runs and sent once it has committed (Notifier never raises).
    def emit(event, round, to: nil)
      @events << [event, round, to]
    end

    def notify!
      events = @events.slice!(0..)
      events.each { |event, round, to| Notifier.notify(event, round, user, to: to) }
    end

    def active_row(round, user_id)
      round.approvers.detect { |a| a.user_id == user_id && a.state != 'replaced' }
    end

    def pending_row!(round)
      row = active_row(round, user.id)
      raise Denied, I18n.t(:error_approvals_already_approved) if row&.state == 'approved'
      raise Denied, I18n.t(:error_approvals_not_approver) unless row&.state == 'pending'

      row
    end

    # nil (keep the order), a pending row to move up, or a User to add. Checked before any change.
    def choose_next(round, next_id)
      id = id_of(next_id)
      return nil if id.zero? || id == user.id

      row = active_row(round, id)
      raise Denied, I18n.t(:error_approvals_already_approved) if row && row.state != 'pending'
      return row if row

      pick([id]).first || raise(Denied, I18n.t(:error_approvals_bad_person))
    end

    # Positions 1..n in the given order (replaced rows are left as they are).
    def renumber(rows)
      rows.each_with_index { |a, i| a.update!(position: i + 1) unless a.position == i + 1 }
    end

    # The one waited on next goes first among the pending rows: a pending approver is moved up,
    # a new person is added there (and so is notified as the one waited on).
    def place_next(round, chosen)
      return unless chosen

      chosen = round.approvers.create!(user: chosen, position: round.approvers.map(&:position).max + 1) if chosen.is_a?(User)
      rows = round.approvers.to_a - [chosen]
      # Before the first pending row, not after the last decided one: a row approved out of turn
      # (or the requester's own, added later) can sit after pending rows.
      rows.insert(rows.index { |a| a.state == 'pending' } || rows.size, chosen)
      renumber(rows)
      round.approvers.reset
    end

    # All at once: nil, or a User to add as a new approver. Naming someone already pending changes
    # nothing (they are asked already); someone who has decided is refused, as in a sequential round.
    def choose_added(round, next_id)
      id = id_of(next_id)
      return nil if id.zero? || id == user.id

      row = active_row(round, id)
      raise Denied, I18n.t(:error_approvals_already_approved) if row && row.state != 'pending'
      return nil if row

      pick([id]).first || raise(Denied, I18n.t(:error_approvals_bad_person))
    end

    def append_added(round, person)
      return unless person

      round.approvers.create!(user: person, position: round.approvers.map(&:position).max + 1)
      round.approvers.reset
    end

    def id_of(value)
      value.is_a?(String) || value.is_a?(Integer) ? value.to_i : 0
    end
  end
end
