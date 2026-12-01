# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalActionsTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  # jsmith (2) asks [2, 3, 4]: his own row is approved on the spot, dlopper (3) is waited on.
  def setup
    super
    enable_approvals(Project.find(1), locked: [5])
    [1, 2].each do |id|
      Role.find(id).add_permission!(:view_approvals)
    end
    Role.find(1).add_permission!(:request_approvals)
    [1, 4].each { |id| Member.create!(project_id: 1, user_id: id, role_ids: [2]) }
    log_user('jsmith', 'jsmith')
    post '/issues/1/approvals', params: { approver_ids: %w[2 3 4] }, xhr: true
  end

  def test_any_order
    as('rhill') { act(:approve) }
    as('dlopper') { act(:approve) }

    assert_equal 'approved', round.state
    assert_includes notes, 'Approved by Robert Hill (2 of 3)'
    assert_includes notes, 'Approved by Dave Lopper (3 of 3)'
  end

  # The assignee is irrelevant: any pending approver approves, whoever the ticket is assigned to
  # and whoever is first in the list.
  def test_assignee_does_not_matter_and_approving_out_of_turn_works
    Issue.find(1).update_column(:assigned_to_id, 1) # none of the approvers

    as('rhill') { act(:approve) } # third in the list, dlopper is waited on

    assert_response :success
    assert_equal 'pending', round.state
    assert_equal 3, round.waiting_on.id
    assert_equal 1, Issue.find(1).assigned_to_id
    assert_includes notes, 'Approved by Robert Hill (2 of 3)'

    as('dlopper') { act(:approve) }

    assert_equal 'approved', round.state
    assert_equal 1, Issue.find(1).assigned_to_id
  end

  def test_next_id_picks_who_is_waited_on
    as('dlopper') { act(:approve, next_id: 4) }

    assert_response :success
    assert_includes response.body, 'Waiting on Robert Hill'
    assert_equal 4, round.waiting_on.id
  end

  def test_next_id_moves_a_pending_approver_up
    as('jsmith') { act(:cancel) }
    as('jsmith') { post '/issues/1/approvals', params: { approver_ids: %w[2 3 4 1] }, xhr: true }
    assert_equal [2, 3, 4, 1], round.approvers.map(&:user_id)

    as('dlopper') { act(:approve, next_id: 1) }

    assert_equal [2, 3, 1, 4], round.approvers.map(&:user_id)
    assert_equal 1, round.waiting_on.id
    assert_equal [1, 2, 3, 4], round.approvers.map(&:position)
  end

  def test_next_id_adds_new_approver
    as('dlopper') { act(:approve) }
    as('rhill') { act(:approve, next_id: 1) }

    added = round.approvers.last
    assert_equal [1, 'pending'], [added.user_id, added.state]
    assert_equal 'pending', round.state
    assert_equal 1, round.waiting_on.id
    assert_equal [3, 4], round.progress
    assert_includes notes, 'Approved by Robert Hill (3 of 4)'
  end

  def test_next_id_new_person_goes_right_after_the_decided_rows
    as('dlopper') { act(:approve, next_id: 1) }

    assert_equal [2, 3, 1, 4], round.approvers.map(&:user_id)
    assert_equal [1, 2, 3, 4], round.approvers.map(&:position)
    assert_equal 1, round.waiting_on.id
    assert_equal [2, 4], round.progress
    assert_equal %w[approved approved pending pending], round.approvers.map(&:state)
  end

  def test_next_id_must_be_somebody_who_can_be_picked
    as('dlopper') { act(:approve, next_id: 5) } # locked user

    assert_response :unprocessable_entity
    assert_equal [1, 3], round.progress
    assert_equal 'pending', round.approvers.find_by(user_id: 3).state
  end

  def test_non_approver_cannot_approve
    before = round.progress

    as('admin') { act(:approve) }

    assert_response :unprocessable_entity
    assert_includes response.body, 'Only an approver who has not decided yet'
    assert_equal before, round.progress
    assert_equal 0, Issue.find(1).journals.where('notes LIKE ?', 'Approved%').count
  end

  def test_double_approve_is_noop
    as('dlopper') do
      act(:approve)
      act(:approve)
    end

    assert_response :unprocessable_entity
    assert_includes response.body, 'Already approved'
    assert_equal 1, Issue.find(1).journals.where('notes LIKE ?', 'Approved by Dave Lopper%').count
    assert_equal [2, 3], round.progress
  end

  def test_approve_note_goes_into_the_journal
    as('dlopper') { act(:approve, note: 'Looks fine') }

    assert_equal "Approved by Dave Lopper (2 of 3)\n\nLooks fine", notes.last
  end

  def test_reject_needs_reason
    as('dlopper') { act(:reject, reason: '  ') }

    assert_response :unprocessable_entity
    assert_includes response.body, 'Reason required'
    assert_equal 'pending', round.state
    assert_equal 'pending', round.approvers.find_by(user_id: 3).state
  end

  def test_reject_then_ask_again
    as('dlopper') { act(:reject, reason: 'No rollback plan') }

    assert_equal 'rejected', round.state
    assert_equal 'rejected', round.approvers.find_by(user_id: 3).state
    assert_equal 'No rollback plan', round.approvers.find_by(user_id: 3).reason
    assert_includes notes, 'Rejected by Dave Lopper: No rollback plan'

    as('jsmith') { act(:ask_again, approver_ids: %w[2 3 4]) }

    again = round
    assert_equal [2, 'pending'], [again.number, again.state]
    assert_equal 'approved', again.approvers.find_by(user_id: 2).state
    assert_equal 3, again.waiting_on.id
    assert_equal 2, Issue.find(1).approval_rounds.count
  end

  def test_ask_again_only_after_a_rejection
    as('jsmith') { act(:ask_again, approver_ids: %w[2 3]) }

    assert_response :unprocessable_entity
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_ask_again_needs_the_requester_or_the_permission
    as('dlopper') { act(:reject, reason: 'No') }

    as('rhill') { act(:ask_again, approver_ids: %w[3]) }

    assert_response :forbidden
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_swap_locked_approver
    User.find(3).update_column(:status, User::STATUS_LOCKED)

    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }

    old = round.approvers.find_by(user_id: 3)
    fresh = round.approvers.find_by(user_id: 1)
    assert_equal 'replaced', old.state
    assert_equal fresh.id, old.replaced_by_id
    assert_equal ['pending', old.position], [fresh.state, fresh.position]
    assert_equal 1, round.waiting_on.id
    assert_equal [1, 3], round.progress
    assert_equal 'Swapped Dave Lopper → Redmine Admin', notes.last
  end

  def test_swap_by_an_approver_but_not_by_a_stranger
    as('admin') { act(:swap, old_id: 4, new_id: 1) }
    assert_response :unprocessable_entity
    assert_equal 'pending', round.approvers.find_by(user_id: 4).state

    as('rhill') { act(:swap, old_id: 3, new_id: 1) }
    assert_equal 'replaced', round.approvers.find_by(user_id: 3).state
  end

  def test_swap_refuses_decided_rows_and_people_already_in_the_round
    as('dlopper') { act(:approve) }

    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }
    assert_response :unprocessable_entity
    as('jsmith') { act(:swap, old_id: 4, new_id: 2) }
    assert_response :unprocessable_entity
    assert_includes response.body, 'already an approver'
    assert_equal [2, 3, 4], round.approvers.map(&:user_id)
  end

  # Add approver, one at a time: the new person goes last and is told when their turn comes.
  def test_add_goes_last_and_is_told_on_their_turn
    ActionMailer::Base.deliveries.clear

    as('jsmith') { act(:add, person_id: 1) }

    assert_response :success
    assert_equal [2, 3, 4, 1], round.approvers.map(&:user_id)
    assert_equal ['pending', 4], [round.approvers.last.state, round.approvers.last.position]
    assert_equal 3, round.waiting_on.id
    assert_equal [1, 4], round.progress
    assert_equal 'Added Redmine Admin as approver', notes.last
    assert_includes response.body, '1 of 4'
    assert_not approval_mail_to?('admin@somenet.foo')

    as('dlopper') { act(:approve) }
    as('rhill') { act(:approve) }

    assert approval_mail_to?('admin@somenet.foo')
    assert_equal 1, round.waiting_on.id
  end

  # The requester in the list counts as approved at once, and the history says so.
  def test_requester_adding_themself_counts_at_once_and_is_logged
    as('jsmith') { act(:cancel) }
    as('jsmith') { post '/issues/1/approvals', params: { approver_ids: %w[3 4] }, xhr: true }

    as('jsmith') { act(:add, person_id: 2) }

    assert_response :success
    mine = round.approvers.find_by(user_id: 2)
    assert_equal 'approved', mine.state
    assert_not_nil mine.decided_at
    assert_equal [1, 3], round.progress
    assert_equal 'pending', round.state
    assert_equal "Added John Smith as approver\nApproved by John Smith as requester (1 of 3)", notes.last
    get '/issues/1'
    assert_select '#approval-panel form[data-action=approve]', 0
  end

  # The requester's approved row sits last; the next approver still goes right before the pending ones.
  def test_next_approver_goes_first_among_pending_after_the_requester_added_themself
    as('jsmith') { act(:cancel) }
    as('jsmith') { post '/issues/1/approvals', params: { approver_ids: %w[3 4 1] }, xhr: true }
    as('jsmith') { act(:add, person_id: 2) }
    assert_equal [3, 4, 1, 2], round.approvers.map(&:user_id)

    as('dlopper') { act(:approve, next_id: 4) }

    assert_equal [3, 4, 1, 2], round.approvers.map(&:user_id)
    assert_equal 4, round.waiting_on.id
  end

  def test_add_by_an_approver_but_not_by_a_stranger
    as('admin') { act(:add, person_id: 1) }
    assert_response :unprocessable_entity
    assert_equal [2, 3, 4], round.approvers.map(&:user_id)

    as('rhill') { act(:add, person_id: 1) }
    assert_response :success
    assert_equal [2, 3, 4, 1], round.approvers.map(&:user_id)
  end

  # Someone swapped out can be added back: the replaced row is ignored and does not count.
  def test_add_brings_back_a_replaced_approver
    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }

    as('jsmith') { act(:add, person_id: 3) }

    assert_response :success
    assert_equal %w[approved replaced pending pending pending], round.approvers.map(&:state)
    assert_equal [1, 4], round.progress
    assert_equal 'Added Dave Lopper as approver', notes.last
  end

  def test_add_refuses_people_in_the_round_and_people_who_cannot_approve
    as('jsmith') { act(:add, person_id: 3) }
    assert_response :unprocessable_entity
    assert_includes response.body, 'already an approver'

    as('jsmith') { act(:add, person_id: 5) } # locked user
    assert_response :unprocessable_entity
    as('jsmith') { act(:add, person_id: ['1']) } # not a plain id
    assert_response :unprocessable_entity

    assert_equal [2, 3, 4], round.approvers.map(&:user_id)
  end

  def test_add_needs_a_pending_round
    as('jsmith') { act(:cancel) }

    as('jsmith') { act(:add, person_id: 1) }

    assert_response :unprocessable_entity
    assert_includes response.body, 'not waiting'
    assert_equal [2, 3, 4], round.approvers.map(&:user_id)
  end

  # Change order: the people still waiting get a new order; decided rows stay first, positions
  # have no gaps, and the new first person is told.
  def test_reorder_puts_the_people_waiting_in_the_new_order_and_tells_the_new_first
    ActionMailer::Base.deliveries.clear

    as('jsmith') { act(:reorder, order: %w[4 3]) }

    assert_response :success
    assert_equal [2, 4, 3], round.approvers.map(&:user_id)
    assert_equal [1, 2, 3], round.approvers.map(&:position)
    assert_equal 4, round.waiting_on.id
    assert_equal [1, 3], round.progress
    assert_equal 'Order changed: Robert Hill → Dave Lopper', notes.last
    assert_includes response.body, 'Waiting on Robert Hill'
    assert approval_mail_to?('rhill@somenet.foo')
    assert_not approval_mail_to?('dlopper@somenet.foo')
  end

  # The requester's own approved row in the middle moves up with the decided rows.
  def test_reorder_keeps_decided_rows_first
    as('jsmith') { act(:cancel) }
    as('jsmith') { post '/issues/1/approvals', params: { approver_ids: %w[3 2 4] }, xhr: true }
    assert_equal %w[pending approved pending], round.approvers.map(&:state)

    as('jsmith') { act(:reorder, order: %w[4 3]) }

    assert_equal [2, 4, 3], round.approvers.map(&:user_id)
    assert_equal [1, 2, 3], round.approvers.map(&:position)
  end

  def test_reorder_by_an_approver_or_a_manager_but_not_by_a_stranger
    as('jsmith') { act(:cancel) }
    as('jsmith') { post '/issues/1/approvals', params: { approver_ids: %w[4 1] }, xhr: true }

    as('dlopper') { act(:reorder, order: %w[1 4]) } # a member, not in the round, no manage_approvals
    assert_response :unprocessable_entity
    assert_equal [4, 1], round.approvers.map(&:user_id)

    as('rhill') { act(:reorder, order: %w[1 4]) } # a pending approver
    assert_response :success
    assert_equal [1, 4], round.approvers.map(&:user_id)

    Role.find(2).add_permission!(:manage_approvals)
    as('dlopper') { act(:reorder, order: %w[4 1]) } # now a manager
    assert_response :success
    assert_equal [4, 1], round.approvers.map(&:user_id)
  end

  def test_reorder_by_an_approver_who_already_approved
    as('jsmith') { act(:add, person_id: 1) }
    as('dlopper') { act(:approve) }

    as('dlopper') { act(:reorder, order: %w[1 4]) }

    assert_response :success
    assert_equal [2, 3, 1, 4], round.approvers.map(&:user_id)
    assert_equal 1, round.waiting_on.id
  end

  def test_reorder_refused_for_a_replaced_approver
    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }

    as('dlopper') { act(:reorder, order: %w[4 1]) }

    assert_response :unprocessable_entity
    assert_equal 1, round.waiting_on.id
  end

  # Only exactly the people waiting now, each once: anything else means the list changed meanwhile.
  def test_reorder_refuses_a_list_that_is_not_the_people_waiting
    before = [round.approvers.map(&:user_id), notes.size]

    [%w[3], %w[3 4 1], %w[3 3 4], %w[2 3 4], %w[4 x], { 'a' => '3' }].each do |order|
      as('jsmith') { act(:reorder, order: order) }
      assert_response :unprocessable_entity
      assert_includes response.body, 'The approvers changed meanwhile'
    end
    as('jsmith') { act(:reorder) }
    assert_response :unprocessable_entity

    assert_equal before, [round.approvers.map(&:user_id), notes.size]
  end

  def test_reorder_with_the_same_order_changes_nothing
    ActionMailer::Base.deliveries.clear
    count = notes.size

    as('jsmith') { act(:reorder, order: %w[3 4]) }

    assert_response :success
    assert_equal count, notes.size
    assert_not approval_mail_to?('dlopper@somenet.foo')
  end

  def test_whoever_moves_themself_first_is_not_told
    ActionMailer::Base.deliveries.clear

    as('rhill') { act(:reorder, order: %w[4 3]) }

    assert_equal 4, round.waiting_on.id
    assert_not approval_mail_to?('rhill@somenet.foo')
    assert_not approval_mail_to?('dlopper@somenet.foo')
  end

  def test_reorder_needs_a_pending_round_with_two_people_waiting
    as('dlopper') { act(:approve) } # only rhill is left
    as('jsmith') { act(:reorder, order: %w[4]) }
    assert_response :unprocessable_entity

    as('jsmith') { act(:cancel) }
    as('jsmith') { act(:reorder, order: %w[4]) }
    assert_response :unprocessable_entity
    assert_includes response.body, 'not waiting'
  end

  def test_order_box_lists_decided_people_fixed_and_the_people_waiting_in_order
    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel button[data-approval-open=reorder]'
      assert_select '#approval-panel form.approval-box[data-action=reorder][action=?]', '/issues/1/approvals/reorder' do
        assert_select '.approval-tag-fixed', 1
        assert_select '.approval-tag-fixed input', 0
        assert_select '.approval-sortable .approval-tag input[name=?]', 'order[]', 2
        assert_select '.approval-sortable .approval-tag:first-child input[value="3"]'
      end
    end
    as('dlopper') do
      get '/issues/1'
      assert_select '#approval-panel form[data-action=reorder]'
      act(:approve)
      get '/issues/1'
      assert_select '#approval-panel form[data-action=reorder]', 0 # one person left
    end
  end

  # Remove: the requester takes a waiting person out without cancelling; the next one is waited on.
  def test_remove_takes_a_waiting_person_out_and_the_next_is_waited_on
    as('jsmith') { act(:remove, person_id: 3) }

    assert_response :success
    row = round.approvers.find_by(user_id: 3)
    assert_equal ['replaced', nil], [row.state, row.replaced_by_id]
    assert_equal 'pending', round.state
    assert_equal 4, round.waiting_on.id
    assert_equal [1, 2], round.progress
    assert_equal 'Removed Dave Lopper as approver', notes.last
    assert_includes response.body, 'Waiting on Robert Hill'
  end

  def test_remove_by_a_manager_but_not_by_an_approver
    as('dlopper') { act(:remove, person_id: 4) }
    assert_response :unprocessable_entity
    assert_equal 'pending', round.approvers.find_by(user_id: 4).state

    Role.find(2).add_permission!(:manage_approvals)
    as('rhill') { act(:remove, person_id: 3) }
    assert_response :success
    assert_equal 'replaced', round.approvers.find_by(user_id: 3).state
  end

  # Removing the last person waiting would approve the round by itself: cancel is the way out.
  def test_remove_refuses_the_last_person_waiting
    as('dlopper') { act(:approve) }

    as('jsmith') { act(:remove, person_id: 4) }

    assert_response :unprocessable_entity
    assert_includes response.body, 'Cancel the approval instead'
    assert_equal 'pending', round.approvers.find_by(user_id: 4).state
    assert_equal 'pending', round.state
  end

  def test_remove_refuses_people_who_are_not_waiting
    before = notes.size

    [2, 1, 0].each do |id| # the requester's approved row, somebody not asked, nobody
      as('jsmith') { act(:remove, person_id: id) }
      assert_response :unprocessable_entity
    end

    assert_equal [2, 3, 4], round.approvers.reject { |a| a.state == 'replaced' }.map(&:user_id)
    assert_equal before, notes.size
  end

  def test_a_removed_person_can_be_added_again
    as('jsmith') { act(:remove, person_id: 3) }

    as('jsmith') { act(:add, person_id: 3) }

    assert_response :success
    assert_equal %w[replaced pending], round.approvers.where(user_id: 3).order(:id).map(&:state)
    assert_equal [1, 3], round.progress
  end

  # The x on a chip: for whoever may cancel, and only while two or more people are waiting.
  def test_remove_x_by_viewer
    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel .approval-chip button[data-approval-open=remove]', 2
      assert_select '#approval-panel .approval-chip button[data-approval-open=remove][data-person="3"]'
      assert_select '#approval-panel form.approval-box[data-action=remove][action=?]', '/issues/1/approvals/remove'
      assert_select '#approval-panel form[data-action=remove] select[name=person_id] option', 2
    end
    as('dlopper') do
      get '/issues/1'
      assert_select '#approval-panel button[data-approval-open=remove]', 0
      assert_select '#approval-panel form[data-action=remove]', 0
    end
    as('dlopper') { act(:approve) }
    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel button[data-approval-open=remove]', 0
      assert_select '#approval-panel form[data-action=remove]', 0
    end
  end

  def test_cancel_by_requester
    as('jsmith') { act(:cancel) }

    assert_equal 'cancelled', round.state
    assert_equal 'Approval cancelled', notes.last
  end

  def test_cancel_by_manager_but_not_by_an_approver
    as('dlopper') { act(:cancel) }
    assert_response :unprocessable_entity
    assert_equal 'pending', round.state

    Role.find(2).add_permission!(:manage_approvals)
    as('rhill') { act(:cancel) }
    assert_equal 'cancelled', round.state
  end

  def test_actions_need_a_pending_round
    as('jsmith') { act(:cancel) }

    as('dlopper') { act(:approve) }

    assert_response :unprocessable_entity
    assert_includes response.body, 'not waiting'
    assert_equal 'cancelled', round.state
  end

  def test_closed_project_refuses_every_action
    Project.find(1).update_column(:status, Project::STATUS_CLOSED)
    before = [round.state, round.progress, Issue.find(1).journals.count]

    as('dlopper') do
      act(:approve)
      assert_refused_as_closed
      act(:reject, reason: 'No')
      assert_refused_as_closed
      act(:swap, old_id: 3, new_id: 1)
      assert_refused_as_closed
      act(:reorder, order: %w[4 3])
      assert_refused_as_closed
    end
    as('jsmith') do
      act(:remove, person_id: 3)
      assert_refused_as_closed
      act(:cancel)
      assert_refused_as_closed
      post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true
      assert_response :forbidden # not a read permission: Redmine itself refuses it
    end

    assert_equal before, [round.state, round.progress, Issue.find(1).journals.count]
  end

  def test_closed_project_refuses_ask_again_too
    as('dlopper') { act(:reject, reason: 'No') }
    Project.find(1).update_column(:status, Project::STATUS_CLOSED)

    as('jsmith') { act(:ask_again, approver_ids: %w[2 3]) }

    assert_response :forbidden # not a read permission: Redmine itself refuses it
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_closed_project_panel_has_no_buttons
    Project.find(1).update_column(:status, Project::STATUS_CLOSED)

    %w[dlopper jsmith].each do |login|
      as(login) do
        get '/issues/1'
        assert_response :success
        assert_select '#approval-panel .approval-pill', text: 'Waiting on Dave Lopper'
        assert_select '#approval-panel button', 0
        assert_select '#approval-panel form', 0
      end
    end
  end

  def test_closed_project_ignores_the_edit_form_switch
    Project.find(1).update_column(:status, Project::STATUS_CLOSED)

    as('jsmith') do
      get '/issues/1/edit'
      assert_select 'input[name=?]', 'issue[approval_requested]', 0
      put '/issues/1', params: { issue: { approval_requested: '0' } }
    end

    assert_equal 'pending', round.state
  end

  def test_panel_boxes_by_viewer
    as('dlopper') do
      get '/issues/1'
      assert_select '#approval-panel form.approval-box[data-action=approve][action=?]', '/issues/1/approvals/approve'
      assert_select '#approval-panel form[data-action=approve] select[name=next_id] option[selected][value="4"]'
      assert_select '#approval-panel form[data-action=approve] [data-approval-assign]', 0 # not the last approver
      assert_select '#approval-panel form[data-action=reject] textarea[name=reason]'
      assert_select '#approval-panel form[data-action=reject] button[disabled]'
      assert_select '#approval-panel form[data-action=swap] select[name=old_id] option', 2
      assert_select '#approval-panel form.approval-box[data-action=add][action=?]', '/issues/1/approvals/add'
      assert_select '#approval-panel form[data-action=add] select[name=person_id] option', 1 # admin, the only one not asked
      assert_select '#approval-panel button[data-approval-open=add]'
      assert_select '#approval-panel form[data-action=cancel]', 0
    end
    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel form[data-action=cancel]'
      assert_select '#approval-panel form[data-action=swap]'
      assert_select '#approval-panel form[data-action=add]'
      assert_select '#approval-panel form[data-action=approve]', 0
    end
  end

  def test_final_approver_is_offered_assign_to
    as('dlopper') { act(:approve) }

    as('rhill') do
      get '/issues/1'
      assert_select 'form[data-action=approve] [data-approval-assign]:not([hidden]) select[name=assign_to_id]'
      assert_select 'form[data-action=approve] select[name=next_id] option[selected]', 0
    end
  end

  def test_assign_to_is_ignored_on_an_intermediate_approval
    as('dlopper') { act(:approve, assign_to_id: 2) }

    assert_response :success
    assert_equal 'pending', round.state
    assert_nil Issue.find(1).assigned_to_id
    assert_empty Issue.find(1).journals.reorder(:id).last.details.select { |d| d.prop_key == 'assigned_to_id' }
  end

  def test_assign_to_is_ignored_when_a_next_approver_is_named
    as('dlopper') { act(:approve) }

    as('rhill') { act(:approve, next_id: 1, assign_to_id: 2) }

    assert_equal 'pending', round.state
    assert_equal 1, round.waiting_on.id
    assert_nil Issue.find(1).assigned_to_id
  end

  def test_assign_to_applies_on_the_final_approval
    as('dlopper') { act(:approve) }

    as('rhill') { act(:approve, assign_to_id: 2) }

    assert_equal 'approved', round.state
    assert_equal 2, Issue.find(1).assigned_to_id
  end

  def test_manager_sees_cancel
    Role.find(2).add_permission!(:manage_approvals)

    as('rhill') do
      get '/issues/1'
      assert_select '#approval-panel button', text: 'Cancel'
    end
  end

  def test_rejected_panel_offers_ask_again_with_the_same_people
    as('dlopper') { act(:reject, reason: 'No rollback plan') }

    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel .approval-reason', text: 'No rollback plan'
      assert_select '#approval-panel button', text: 'Ask again'
      assert_select '#approval-panel form[action=?]', '/issues/1/approvals/ask_again'
      assert_select '#approval-panel form[data-action=ask] .approval-tags .approval-tag', 3
    end
  end

  # The tabbed history (History / Notes / Property changes) is redrawn after a panel action: it
  # must carry what a full reload carries, or the Notes tab shows nothing.
  def test_panel_refresh_redraws_the_history_tabs_with_the_new_note
    as('dlopper') { act(:approve, note: 'Looks fine to me') }

    assert_response :success
    body = response.body
    assert_includes body, 'tab-content-history'
    assert_includes body, 'has-notes'
    assert_includes body, 'Looks fine to me'
    assert_includes body, 'id=\\"tab-notes\\"' # the Notes tab itself (the JS string escapes quotes)
  end

  # innerHTML does not run the inline script core renders to pick the tab (that script also
  # un-hides the journals), so the refresh applies the tab itself, keeping the one the user was on.
  def test_panel_refresh_reapplies_the_selected_history_tab
    as('dlopper') { act(:approve) }

    assert_includes response.body, "querySelector('.tabs a.selected')"
    assert_includes response.body, 'tab.onclick.call'
  end

  # The tab links must point at the ticket page, as after a page load: built from this request
  # they would point at /issues/1/approvals, and core writes the link into the address bar.
  def test_panel_refresh_tab_links_point_at_the_ticket
    as('dlopper') { act(:approve, note: 'Looks fine') }

    assert_includes response.body, 'href=\"/issues/1?tab=notes\"'
    assert_not_includes response.body, '/approvals?tab='
  end

  # edit form switch (R8)

  def test_edit_form_shows_the_switch_ticked_while_a_round_waits
    as('jsmith') do
      get '/issues/1/edit'
      assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]'
    end
    as('dlopper') do
      get '/issues/1/edit'
      assert_select 'input[name=?]', 'issue[approval_requested]', 0
    end
  end

  def test_unticking_the_switch_cancels_the_round
    as('jsmith') do
      put '/issues/1', params: { issue: { subject: 'Cancelled by switch', approval_requested: '0' } }
      assert_redirected_to '/issues/1'
      assert_equal I18n.t(:notice_successful_update), flash[:notice]
      follow_redirect!
      assert_response :success
    end

    assert_equal 'cancelled', round.state
    assert_equal 'Approval cancelled', notes.last
    assert_equal 'Cancelled by switch', Issue.find(1).subject
  end

  def test_unticking_through_the_rest_api
    post '/logout'
    with_settings rest_api_enabled: '1' do
      put '/issues/1.json', params: { issue: { subject: 'Cancelled by API', approval_requested: '0' } }.to_json,
                            headers: api_headers('jsmith', 'jsmith')
    end

    assert_response :no_content
    assert_equal 'cancelled', round.state
    assert_equal 'Cancelled by API', Issue.find(1).subject
  end

  def test_ticking_through_the_rest_api
    Issue.find(2).update_column(:project_id, 1)
    post '/logout'
    with_settings rest_api_enabled: '1' do
      put '/issues/2.json', params: { issue: { approval_requested: '1', approval_approver_ids: [3] } }.to_json,
                            headers: api_headers('jsmith', 'jsmith')
    end

    assert_response :no_content
    assert_equal 3, Issue.find(2).approval_round.waiting_on.id
  end

  def test_unticking_is_ignored_for_people_who_cannot_cancel
    as('dlopper') do
      put '/issues/1', params: { issue: { subject: 'Not cancelled', approval_requested: '0' } }
    end

    assert_equal 'pending', round.state
    assert_equal 'Not cancelled', Issue.find(1).subject
  end

  def test_leaving_the_switch_ticked_changes_nothing
    as('jsmith') do
      put '/issues/1', params: { issue: { subject: 'Still waiting', approval_requested: '1', approval_approver_ids: ['3'] } }
    end

    assert_equal 'pending', round.state
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_ticking_the_switch_on_a_ticket_without_a_round_starts_one
    Issue.find(2).update_column(:project_id, 1)
    as('jsmith') do
      get '/issues/2/edit'
      assert_select 'input[type=checkbox][name=?]', 'issue[approval_requested]'
      assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]', 0
      put '/issues/2', params: { issue: { subject: 'Now needs approval', approval_requested: '1', approval_approver_ids: %w[3 4] } }
      assert_redirected_to '/issues/2'
      assert_equal I18n.t(:notice_successful_update), flash[:notice]
      follow_redirect!
      assert_response :success
    end

    started = Issue.find(2).approval_round
    assert_equal [3, 4], started.approvers.map(&:user_id)
    assert_equal 3, started.waiting_on.id
    assert_equal 'Approval requested from Dave Lopper, Robert Hill', Issue.find(2).journals.reorder(:id).last.notes
  end

  def test_ticking_the_switch_without_approvers_refuses_the_save
    Issue.find(2).update_column(:project_id, 1)
    as('jsmith') do
      put '/issues/2', params: { issue: { subject: 'Nobody to ask', approval_requested: '1', approval_approver_ids: [''] } }
    end

    assert_response :success
    assert_select '#errorExplanation', /approver/i
    assert_nil Issue.find(2).approval_round
    assert_not_equal 'Nobody to ask', Issue.find(2).subject
  end

  def test_ticking_the_switch_is_ignored_after_a_rejection
    as('dlopper') { act(:reject, reason: 'No') }

    as('jsmith') do
      put '/issues/1', params: { issue: { subject: 'Try again', approval_requested: '1', approval_approver_ids: ['3'] } }
    end

    assert_equal 1, Issue.find(1).approval_rounds.count
    assert_equal 'rejected', round.state
  end

  private

  def as(login)
    post '/logout'
    log_user(login, login == 'dlopper' || login == 'rhill' ? 'foo' : login)
    yield
  end

  def act(name, params = {})
    post "/issues/1/approvals/#{name}", params: params, xhr: true
  end

  def assert_refused_as_closed
    assert_response :unprocessable_entity
    assert_includes response.body, 'closed or archived'
  end

  def api_headers(login, password)
    { 'CONTENT_TYPE' => 'application/json',
      'Authorization' => ActionController::HttpAuthentication::Basic.encode_credentials(login, password) }
  end

  def round
    Issue.find(1).approval_round
  end

  def notes
    Issue.find(1).journals.reorder(:id).map(&:notes)
  end

  # An approval mail (not Redmine's own issue mail) went to this address.
  def approval_mail_to?(address)
    ActionMailer::Base.deliveries.any? { |m| m.message_id !~ /redmine\.(journal|issue)-/ && m.to.include?(address) }
  end
end
