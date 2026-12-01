# frozen_string_literal: true

module Approvals
  module IssuePatch
    def self.prepended(base)
      base.has_many :approval_rounds, dependent: :destroy
      # The switch of the ticket form (and the API). New tickets: people who may request approvals.
      # Existing tickets: anyone who sees approvals; Flow decides who may start or cancel a round.
      base.safe_attributes 'approval_requested', 'approval_approver_ids', 'approval_seen',
                           if: lambda { |issue, user|
                             user.allowed_to?(issue.new_record? ? :request_approvals : :view_approvals, issue.project)
                           }
      base.validate :approvals_need_approvers
      base.validate :approvals_lock
      base.after_commit :approvals_apply_switch, on: %i[create update]
    end

    attr_accessor :approval_requested, :approval_approver_ids

    # Sent back by the edit form (Flow.seen of the round it was drawn from). When the round has
    # moved on since, the form's switch is stale and is ignored; the REST API sends none.
    attr_accessor :approval_seen

    # Set by the issue list (see IssueQueryPatch.load_rounds) so its column costs no query per row.
    attr_accessor :listed_approval_round

    # The latest round (highest number), or nil if approval was never requested.
    def approval_round
      approval_rounds.reorder(number: :desc).first
    end

    # Text of the list's "Approval" column, from the round the list preloaded (no query per row).
    def approval
      round = listed_approval_round
      case round&.state
      when 'pending'
        done, total = round.progress
        "#{I18n.t(:label_approvals_waiting_on, name: Approvals::Flow.names_of(round.waiting_on_users))} · #{done}/#{total}"
      when 'approved' then I18n.t(:label_approvals_approved)
      when 'rejected' then I18n.t(:label_approvals_rejected)
      end
    end

    # The switch value, unless the form it came from is out of date (then nobody asked for anything).
    # One rule for the validations, the save and the form: Redmine's AJAX refresh of the form
    # (status, tracker, project, category) re-draws it with a fresh marker, so the form must show
    # this value, not the raw posted one, or the next save would honour a stale switch.
    def approval_switch
      return nil if approval_requested.nil?
      return nil if approval_seen && approval_seen != Approvals::Flow.seen(approval_round)

      approval_requested
    end

    private

    def approval_requested?
      approval_switch == '1' && project.present?
    end

    # Switch on with nobody to ask: refuse the save (when a round could start from it).
    def approvals_need_approvers
      return unless approval_requested?

      flow = Approvals::Flow.new(self, User.current)
      return unless flow.can_ask?(approval_round)
      return unless flow.pick(approval_approver_ids).empty?

      errors.add(:base, I18n.t(:error_approvals_no_approvers))
    end

    # A locked status cannot be set while the latest round waits or was rejected, nor in the same
    # save that switches approval on (the round would start in a locked status). Runs for every
    # save that sets the status, new tickets included: forms, bulk edit, API and the plugin's own
    # final approval (which marks the round approved first).
    def approvals_lock
      return unless new_record? || status_id_changed?

      setting = ApprovalProjectSetting.for(project) if project
      return unless setting&.locked_status_ids&.include?(status_id)

      round = new_record? ? nil : approval_round
      who = if %w[pending rejected].include?(round&.state)
              round.state == 'rejected' ? [round.requester] : round.waiting_on_users
            elsif approval_requested?
              first_asked(round, setting)
            end
      who = Array(who).compact
      return if who.empty?

      errors.add(:base, I18n.t(:error_approvals_locked, name: Approvals::Flow.names_of(who)))
    end

    # Whoever a round started by this save would wait on: the picked people other than the requester,
    # all of them in an "all at once" project, else only the first. Empty when no round starts, or it
    # completes on the spot (only the requester).
    def first_asked(round, setting)
      flow = Approvals::Flow.new(self, User.current)
      return [] unless flow.can_ask?(round)

      asked = flow.pick(approval_approver_ids).reject { |u| u.id == User.current.id }
      setting.parallel? ? asked : asked.first(1)
    end

    # Runs after the ticket is saved: switch on starts a round, switch off cancels the waiting one
    # (both exactly like the panel buttons, same rules). Anything the user may not do is ignored.
    def approvals_apply_switch
      requested = approval_switch
      return if requested.nil?

      ids = approval_approver_ids
      self.approval_requested = nil # one run per save, whatever saves this object next
      # Flow works on its own copy: the controller still needs this object's current_journal
      # (it reads it right after the save) and Flow's journal writer resets it.
      copy = Issue.find(id)
      flow = Approvals::Flow.new(copy, User.current)
      round = copy.approval_round
      if requested == '1'
        flow.start(ids) if flow.can_ask?(round)
      elsif round&.state == 'pending'
        flow.cancel
      end
    rescue Approvals::Flow::Denied => e
      Rails.logger.warn "approvals: switch ignored for issue ##{id}: #{e.message}"
    end
  end
end
