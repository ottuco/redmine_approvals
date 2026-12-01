# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalLockTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  # Locked: Closed (5). On full approval: Resolved (3). jsmith (2) asks [2, 3]: his own row is
  # approved on the spot, so issue 1 waits on dlopper (3).
  def setup
    super
    enable_approvals(Project.find(1), locked: [5], approved_status: 3)
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    log_user('jsmith', 'jsmith')
    post '/issues/1/approvals', params: { approver_ids: %w[2 3] }, xhr: true
  end

  def test_cannot_close_while_pending
    put '/issues/1', params: { issue: { status_id: 5 } }

    assert_response :success
    assert_select '#errorExplanation', /Needs approval first: waiting on Dave Lopper/
    assert_equal 1, Issue.find(1).status_id
  end

  def test_rejected_round_names_the_requester
    as('dlopper') { post '/issues/1/approvals/reject', params: { reason: 'No' }, xhr: true }

    as('jsmith') { put '/issues/1', params: { issue: { status_id: 5 } } }

    assert_select '#errorExplanation', /Needs approval first: waiting on John Smith/
    assert_equal 1, Issue.find(1).status_id
  end

  def test_cancelled_round_does_not_lock
    post '/issues/1/approvals/cancel', xhr: true

    put '/issues/1', params: { issue: { status_id: 5 } }

    assert_redirected_to '/issues/1'
    assert_equal 5, Issue.find(1).status_id
  end

  def test_bulk_update_blocked
    post '/issues/bulk_update', params: { ids: [1], issue: { status_id: 5 } }

    assert_equal 1, Issue.find(1).status_id
    assert_select '#errorExplanation', /Failed to save 1 issue\(s\) on 1 selected: #1/
    assert_select '#errorExplanation li', /Needs approval first: waiting on Dave Lopper/
  end

  def test_api_blocked
    post '/logout'
    with_settings rest_api_enabled: '1' do
      put '/issues/1.json', params: { issue: { status_id: 5 } }.to_json,
                            headers: api_headers('jsmith', 'jsmith')
    end

    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)['errors'], 'Needs approval first: waiting on Dave Lopper'
    assert_equal 1, Issue.find(1).status_id
  end

  def test_other_statuses_move_freely
    put '/issues/1', params: { issue: { status_id: 2 } }

    assert_redirected_to '/issues/1'
    assert_equal 2, Issue.find(1).status_id
  end

  def test_no_round_no_lock
    Issue.find(2).update_column(:project_id, 1)

    put '/issues/2', params: { issue: { status_id: 5 } }

    assert_redirected_to '/issues/2'
    assert_equal 5, Issue.find(2).status_id
  end

  def test_final_approval_moves_status_and_assigns
    before = Issue.find(1).journals.count

    as('dlopper') { post '/issues/1/approvals/approve', params: { assign_to_id: 2 }, xhr: true }

    assert_response :success
    issue = Issue.find(1)
    assert_equal [3, 2], [issue.status_id, issue.assigned_to_id]
    assert_equal 'approved', issue.approval_round.state
    assert_equal before + 1, issue.journals.count
    journal = issue.journals.reorder(:id).last
    assert_equal 'Approved by Dave Lopper (2 of 2)', journal.notes
    assert_equal %w[assigned_to_id status_id], journal.details.map(&:prop_key).sort
  end

  def test_workflow_disallows_status_move
    WorkflowTransition.where(role_id: 2, new_status_id: 3).delete_all

    as('dlopper') { post '/issues/1/approvals/approve', params: { assign_to_id: 2 }, xhr: true }

    assert_response :success
    issue = Issue.find(1)
    assert_equal 1, issue.status_id
    assert_equal 'approved', issue.approval_round.state
    assert_includes issue.journals.reorder(:id).last.notes, 'Approved; status not changed: workflow does not allow it'
  end

  def test_unassignable_person_is_skipped
    as('dlopper') { post '/issues/1/approvals/approve', params: { assign_to_id: 5 }, xhr: true } # locked user

    issue = Issue.find(1)
    assert_equal 3, issue.status_id
    assert_nil issue.assigned_to_id
  end

  def test_after_approval_close_allowed
    as('dlopper') { post '/issues/1/approvals/approve', xhr: true }

    as('jsmith') { put '/issues/1', params: { issue: { status_id: 5 } } }

    assert_redirected_to '/issues/1'
    assert_equal 5, Issue.find(1).status_id
  end

  def test_requester_only_round_moves_status
    post '/issues/1/approvals/cancel', xhr: true

    post '/issues/1/approvals', params: { approver_ids: %w[2] }, xhr: true

    issue = Issue.find(1)
    assert_equal 'approved', issue.approval_round.state
    assert_equal 3, issue.status_id
    journals = issue.journals.where('notes LIKE ?', 'Approved by John Smith%')
    assert_equal ['Approved by John Smith (1 of 1)'], journals.map(&:notes)
    assert_equal ['status_id'], journals.first.details.map(&:prop_key)
  end

  def test_moved_to_project_without_module
    Issue.find(1).update_columns(project_id: 2, category_id: nil, fixed_version_id: nil)

    put '/issues/1', params: { issue: { status_id: 5 } }
    assert_redirected_to '/issues/1'
    assert_equal 5, Issue.find(1).status_id

    get '/issues/1'
    assert_response :success
    assert_select '#approval-panel', 0
  end

  def test_stale_issue_still_completes
    issue = Issue.find(1) # loaded now, changed under it by someone else
    Issue.where(id: 1).update_all('lock_version = lock_version + 1')
    User.current = User.find(3)

    Approvals::Flow.new(issue, User.current).approve

    fresh = Issue.find(1)
    assert_equal 'approved', fresh.approval_round.state
    assert_equal 3, fresh.status_id
    assert_equal 'Approved by Dave Lopper (2 of 2)', fresh.journals.reorder(:id).last.notes
  ensure
    User.current = nil
  end

  def test_stale_issue_still_gets_the_journal_on_a_plain_approval
    Issue.find(1).approval_round.approvers.create!(user: User.find(4), position: 3)
    issue = Issue.find(1)
    Issue.where(id: 1).update_all('lock_version = lock_version + 1')
    User.current = User.find(3)
    Approvals::Flow.new(issue, User.current).approve

    assert_equal 'Approved by Dave Lopper (2 of 3)', Issue.find(1).journals.reorder(:id).last.notes
  ensure
    User.current = nil
  end

  # The switch and a locked status in one save: the round would start in the locked status.

  def test_switch_and_locked_status_in_one_save_is_refused
    Issue.find(2).update_column(:project_id, 1)

    put '/issues/2', params: { issue: { status_id: 5, approval_requested: '1', approval_approver_ids: %w[3] } }

    assert_response :success
    assert_select '#errorExplanation', /Needs approval first: waiting on Dave Lopper/
    assert_nil Issue.find(2).approval_round
    assert_not_equal 5, Issue.find(2).status_id
  end

  def test_switch_and_locked_status_in_one_save_is_refused_by_the_api
    Issue.find(2).update_column(:project_id, 1)
    post '/logout'
    with_settings rest_api_enabled: '1' do
      put '/issues/2.json', params: { issue: { status_id: 5, approval_requested: '1', approval_approver_ids: %w[3] } }.to_json,
                            headers: api_headers('jsmith', 'jsmith')
    end

    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)['errors'], 'Needs approval first: waiting on Dave Lopper'
    assert_nil Issue.find(2).approval_round
  end

  def test_switch_and_an_unlocked_status_in_one_save_is_fine
    Issue.find(2).update_column(:project_id, 1)

    put '/issues/2', params: { issue: { status_id: 3, approval_requested: '1', approval_approver_ids: %w[3] } }

    assert_redirected_to '/issues/2'
    assert_equal 3, Issue.find(2).approval_round.waiting_on.id
  end

  def test_switch_off_with_a_locked_status_is_fine
    Issue.find(2).update_column(:project_id, 1)

    put '/issues/2', params: { issue: { status_id: 5, approval_requested: '0' } }

    assert_redirected_to '/issues/2'
    assert_equal 5, Issue.find(2).status_id
  end

  def test_requester_only_switch_with_a_locked_status_completes_on_the_spot
    Issue.find(2).update_column(:project_id, 1)

    put '/issues/2', params: { issue: { status_id: 5, approval_requested: '1', approval_approver_ids: %w[2] } }

    assert_redirected_to '/issues/2'
    assert_equal 'approved', Issue.find(2).approval_round.state
  end

  def test_new_ticket_in_a_locked_status_with_the_switch_on_is_refused
    allow_new_tickets_in_closed
    assert_no_difference 'Issue.count' do
      post '/projects/ecookbook/issues', params: {
        issue: { subject: 'Born locked', tracker_id: 1, priority_id: 5, status_id: 5,
                 approval_requested: '1', approval_approver_ids: %w[2 3] }
      }
    end

    assert_response :success
    assert_select '#errorExplanation', /Needs approval first: waiting on Dave Lopper/
  end

  def test_new_ticket_in_a_locked_status_with_the_switch_on_is_refused_by_the_api
    allow_new_tickets_in_closed
    post '/logout'
    with_settings rest_api_enabled: '1' do
      assert_no_difference 'Issue.count' do
        post '/projects/ecookbook/issues.json',
             params: { issue: { subject: 'Born locked', tracker_id: 1, priority_id: 5, status_id: 5,
                                approval_requested: '1', approval_approver_ids: %w[2 3] } }.to_json,
             headers: api_headers('jsmith', 'jsmith')
      end
    end

    assert_response :unprocessable_entity
    assert_includes JSON.parse(response.body)['errors'], 'Needs approval first: waiting on Dave Lopper'
  end

  def test_new_ticket_in_a_locked_status_without_the_switch_is_fine
    allow_new_tickets_in_closed
    assert_difference 'Issue.count', 1 do
      post '/projects/ecookbook/issues', params: {
        issue: { subject: 'Born locked, no approval', tracker_id: 1, priority_id: 5, status_id: 5,
                 approval_requested: '0' }
      }
    end

    assert_equal 5, Issue.order(:id).last.status_id
  end

  private

  # Manager may create a Bug directly in Closed (workflow: from "new ticket" to Closed).
  def allow_new_tickets_in_closed
    WorkflowTransition.create!(role_id: 1, tracker_id: 1, old_status_id: 0, new_status_id: 5)
  end

  def as(login)
    post '/logout'
    log_user(login, login == 'dlopper' ? 'foo' : login)
    yield
  end

  def api_headers(login, password)
    { 'CONTENT_TYPE' => 'application/json',
      'Authorization' => ActionController::HttpAuthentication::Basic.encode_credentials(login, password) }
  end
end
