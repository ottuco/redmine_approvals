# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalStartTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  def setup
    super
    enable_approvals(Project.find(1), locked: [5])
    Role.find(1).add_permission!(:request_approvals)
    Role.find(1).add_permission!(:view_approvals)
    Role.find(2).add_permission!(:view_approvals)
  end

  def test_new_ticket_with_switch_starts_round
    log_user('jsmith', 'jsmith')

    assert_difference 'Issue.count', 1 do
      post_new_ticket('approval_requested' => '1', 'approval_approver_ids' => ['2', '3'])
    end

    issue = Issue.order(:id).last
    round = issue.approval_round
    assert_equal [2, 3], round.approvers.map(&:user_id)
    assert_equal 'approved', round.approvers.first.state
    assert_equal 3, round.waiting_on.id
    assert_equal [1, 2], round.progress
    assert_equal "Approval requested from John Smith, Dave Lopper\nApproved by John Smith as requester (1 of 2)",
                 issue.journals.reorder(:id).last.notes
  end

  def test_new_ticket_without_switch_has_no_round
    log_user('jsmith', 'jsmith')

    post_new_ticket('approval_requested' => '0', 'approval_approver_ids' => ['2', '3'])

    assert_nil Issue.order(:id).last.approval_round
  end

  def test_new_ticket_switch_without_approvers_is_refused
    log_user('jsmith', 'jsmith')

    assert_no_difference 'Issue.count' do
      post_new_ticket('approval_requested' => '1', 'approval_approver_ids' => [''])
    end

    assert_response :success
    assert_select '#errorExplanation', /approver/i
  end

  # A private ticket can only be approved by people who can see it; the form refuses up front
  # instead of creating the ticket and dropping the approvers afterwards.
  def test_new_private_ticket_refuses_approvers_who_cannot_see_it
    log_user('jsmith', 'jsmith')

    assert_no_difference ['Issue.count', 'ApprovalRound.count'] do
      post_new_ticket('approval_requested' => '1', 'approval_approver_ids' => ['3'], 'is_private' => '1')
    end

    assert_response :success
    assert_select '#errorExplanation', /Pick at least one approver/
  end

  def test_new_private_ticket_starts_the_round_with_approvers_who_can_see_it
    Role.find(2).update!(issues_visibility: 'all') # this role sees private tickets too
    log_user('jsmith', 'jsmith')

    assert_difference 'Issue.count', 1 do
      post_new_ticket('approval_requested' => '1', 'approval_approver_ids' => ['3'], 'is_private' => '1')
    end

    assert_equal 3, Issue.order(:id).last.approval_round.waiting_on.id
  end

  def test_new_private_ticket_form_does_not_offer_people_who_cannot_see_it
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/issues/new', params: { issue: { is_private: '1' } }

    assert_response :success
    assert_select '.approval-add option[value="3"]', 0
    assert_select '.approval-add option[value="2"]'
  end

  def test_new_ticket_without_permission_ignores_the_switch
    log_user('dlopper', 'foo')

    post_new_ticket('approval_requested' => '1', 'approval_approver_ids' => ['3'])

    assert_nil Issue.order(:id).last.approval_round
  end

  def test_form_shows_switch_on_by_default
    enable_approvals(Project.find(1), default_on: true, approvers: [3])
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/issues/new'

    assert_response :success
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]'
    assert_select '.approval-tag input[type=hidden][name=?][value="3"]', 'issue[approval_approver_ids][]'
    assert_select '.approval-add option[value="3"]', 0
    assert_select '.approval-add option[value="2"]'
  end

  def test_form_switch_is_off_by_default
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/issues/new'

    assert_select 'input[type=checkbox][name=?]', 'issue[approval_requested]'
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]', 0
  end

  def test_form_keeps_the_choice_when_the_form_reloads
    enable_approvals(Project.find(1), default_on: true, approvers: [3])
    log_user('jsmith', 'jsmith')

    post '/projects/ecookbook/issues/new.js', params: {
      issue: { tracker_id: 2, approval_requested: '0', approval_approver_ids: [''] }
    }, xhr: true

    assert_response :success
    assert_no_match(/approval_requested[^>]*checked/, response.body)
  end

  def test_switch_hidden_without_module
    Project.find(1).disable_module!('approvals')
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/issues/new'

    assert_response :success
    assert_select 'input[name=?]', 'issue[approval_requested]', 0
  end

  def test_edit_form_offers_the_switch_unticked_without_a_round
    log_user('jsmith', 'jsmith')

    get '/issues/1/edit'

    assert_response :success
    assert_select 'input[type=checkbox][name=?]', 'issue[approval_requested]'
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]', 0
  end

  def test_ask_for_approval_on_existing_ticket
    log_user('jsmith', 'jsmith')

    ask(1, ['3'])

    assert_response :success
    assert_equal 'text/javascript', response.media_type
    assert_includes response.body, 'approval-panel'
    round = Issue.find(1).approval_round
    assert_equal 3, round.waiting_on.id
    assert_equal [0, 1], round.progress
    assert_equal 'Approval requested from Dave Lopper', Issue.find(1).journals.reorder(:id).last.notes
    assert_includes response.body, 'Waiting on Dave Lopper'
  end

  def test_requester_only_round_completes_immediately
    enable_approvals(Project.find(1), locked: [5], approved_status: 3)
    log_user('jsmith', 'jsmith')

    ask(1, ['2'])

    round = Issue.find(1).approval_round
    assert_equal 'approved', round.state
    notes = Issue.find(1).journals.reorder(:id).map(&:notes)
    assert_equal ['Approval requested from John Smith', 'Approved by John Smith (1 of 1)'], notes.last(2)
  end

  def test_ask_keeps_only_people_who_can_be_picked
    log_user('jsmith', 'jsmith')

    # 3 twice, admin (not a project member), 5 (locked), junk, and a nested value
    ask(1, ['3', '3', '1', '5', 'x', '0', ''])

    assert_equal [3], Issue.find(1).approval_round.approvers.map(&:user_id)
  end

  def test_ask_with_nobody_valid_is_refused
    log_user('jsmith', 'jsmith')

    ask(1, ['1', '5'])

    assert_response :unprocessable_entity
    assert_includes response.body, 'Pick at least one approver'
    assert_nil Issue.find(1).approval_round
  end

  def test_ask_while_pending_is_refused
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])

    ask(1, ['2', '3'])

    assert_response :unprocessable_entity
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_ask_after_approval_is_refused
    log_user('jsmith', 'jsmith')
    ask(1, ['2'])
    assert_equal 'approved', Issue.find(1).approval_round.state

    ask(1, ['3'])

    assert_response :unprocessable_entity
    assert_includes response.body, 'be requested now'
    assert_equal 1, Issue.find(1).approval_rounds.count
  end

  def test_ask_after_rejection_is_refused
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])
    Issue.find(1).approval_round.update!(state: 'rejected')

    ask(1, ['3'])

    assert_response :unprocessable_entity
    assert_equal 1, Issue.find(1).approval_rounds.count
    assert_equal 'rejected', Issue.find(1).approval_round.state
  end

  def test_ask_without_permission_is_forbidden
    log_user('dlopper', 'foo')

    ask(1, ['3'])

    assert_response :forbidden
    assert_nil Issue.find(1).approval_round
  end

  def test_second_round_gets_the_next_number
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])
    Issue.find(1).approval_round.update!(state: 'cancelled')

    ask(1, ['3'])

    assert_equal [1, 2], Issue.find(1).approval_rounds.order(:number).map(&:number)
  end

  def test_round_number_is_unique_per_issue
    ask_as_jsmith = lambda { ApprovalRound.create!(issue_id: 1, requester_id: 2, number: 1) }
    ask_as_jsmith.call

    assert_raises(ActiveRecord::RecordNotUnique) { ask_as_jsmith.call }
  end

  def test_panel_buttons_by_viewer
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])

    switch_user('dlopper', 'foo')
    get '/issues/1'
    assert_select '#approval-panel[data-issue-id="1"]'
    assert_select '#approval-panel button', text: 'Approve'
    assert_select '#approval-panel button', text: 'Reject'
    assert_select '#approval-panel button', text: 'Swap approver'
    assert_select '#approval-panel button', text: 'Cancel', count: 0

    switch_user('jsmith', 'jsmith')
    get '/issues/1'
    assert_select '#approval-panel button', text: 'Swap approver'
    assert_select '#approval-panel button', text: 'Cancel'
    assert_select '#approval-panel button', text: 'Approve', count: 0

    switch_user('admin', 'admin')
    get '/issues/1'
    assert_select '#approval-panel'
    assert_select '#approval-panel button', text: 'Cancel' # admin manages approvals
    assert_select '#approval-panel button', text: 'Approve', count: 0
    assert_select '#approval-panel button', text: 'Swap approver', count: 0
  end

  def test_no_panel_without_view_permission
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])
    Role.find(2).remove_permission!(:view_approvals)

    switch_user('dlopper', 'foo')
    get '/issues/1'

    assert_response :success
    assert_select '#approval-panel', 0
  end

  def test_panel_shows_people_count_and_lock_line
    log_user('jsmith', 'jsmith')
    ask(1, ['2', '3'])

    get '/issues/1'

    assert_select '#approval-panel .approval-pill', text: 'Waiting on Dave Lopper'
    assert_select '#approval-panel .approval-count', text: '1 of 2'
    assert_select '#approval-panel .approval-chip', 2
    assert_select '#approval-panel .approval-chip.approval-ok', text: /John Smith/
    assert_select '#approval-panel .approval-chip.approval-wait', text: /Dave Lopper/
    assert_select '#approval-panel .approval-lock', text: /Closed unlock when approved/
  end

  def test_approved_round_collapses_to_one_line
    log_user('jsmith', 'jsmith')
    ask(1, ['2'])

    get '/issues/1'

    assert_select '#approval-panel .approval-pill', text: 'Approved'
    assert_select '#approval-panel .approval-count', text: /1 of 1/
    assert_select '#approval-panel .approval-chip', 0
    assert_select '#approval-panel button', 0
  end

  # No round: the box is drawn hidden with its picker open, and the plain "Ask for approval" link
  # that opens it waits in a template (approvals.js puts it in the ticket's top action row).
  def test_no_round_hides_the_box_and_offers_the_top_link
    log_user('jsmith', 'jsmith')

    get '/issues/1'

    assert_select '#approval-panel[hidden]'
    assert_select '#approval-panel template.approval-ask-template', 1
    assert_includes css_select('#approval-panel template.approval-ask-template').first.to_html, 'Ask for approval'
    assert_select '#approval-panel button[data-approval-open=ask]', 0
    assert_select '#approval-panel form[data-remote=true][data-action=ask][action=?]', '/issues/1/approvals'
    assert_select '#approval-panel form[data-action=ask][hidden]', 0
  end

  # Once a round exists, in any state, the box shows as before and there is no top link.
  def test_a_round_in_any_state_shows_the_box_without_the_top_link
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])

    %w[pending rejected cancelled approved].each do |state|
      Issue.find(1).approval_round.update_column(:state, state)
      get '/issues/1'

      assert_select '#approval-panel[hidden]', 0, state
      assert_select '#approval-panel', 1, state
      assert_select '#approval-panel template.approval-ask-template', 0, state
    end
    assert_select '#approval-panel button[data-approval-open=ask]', 0 # approved: nothing to ask
    Issue.find(1).approval_round.update_column(:state, 'cancelled')
    get '/issues/1'
    assert_select '#approval-panel button[data-approval-open=ask]', text: 'Ask for approval'
  end

  # Asking redraws the box with the round: shown, and no template left for the top link.
  def test_asking_redraws_a_visible_box_without_the_top_link
    log_user('jsmith', 'jsmith')

    ask(1, ['3'])

    assert_response :success
    assert_includes response.body, 'placeAskLink'
    assert_not_includes response.body, 'approval-ask-template'
    assert_no_match(/id=\\?"approval-panel\\?"[^>]*hidden/, response.body)
  end

  # A refused ask keeps the box open with the message, so it is not lost behind the hidden box.
  def test_a_refused_ask_keeps_the_box_open
    log_user('jsmith', 'jsmith')

    ask(1, [])

    assert_response :unprocessable_entity
    assert_includes response.body, 'Pick at least one approver'
    assert_includes response.body, 'approval-ask-template'
    assert_no_match(/id=\\?"approval-panel\\?"[^>]*hidden/, response.body)
  end

  def test_no_panel_on_a_ticket_with_no_round_for_a_viewer_who_cannot_ask
    log_user('dlopper', 'foo')

    get '/issues/1'

    assert_response :success
    assert_select '#approval-panel', 0
  end

  def test_panel_survives_a_deleted_approver
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])
    User.find(3).destroy

    get '/issues/1'

    assert_response :success
    assert_select '#approval-panel .approval-pill', text: 'Waiting on (removed user)'
  end

  def test_ticket_page_without_module_has_no_panel_and_no_round_query
    Project.find(1).disable_module!('approvals')
    log_user('jsmith', 'jsmith')
    queries = []
    sub = ActiveSupport::Notifications.subscribe('sql.active_record') { |*, p| queries << p[:sql] }

    get '/issues/1'
    ActiveSupport::Notifications.unsubscribe(sub)

    assert_response :success
    assert_select '#approval-panel', 0
    # The only one allowed is the "My approvals (n)" count in the top bar, the same on every page.
    assert_equal 1, queries.grep(/approval_rounds/).size
    assert_match(/\ASELECT COUNT\(\*\) FROM .issues./, queries.grep(/approval_rounds/).first)
  end

  def test_panel_not_shown_without_module
    log_user('jsmith', 'jsmith')
    ask(1, ['3'])
    Project.find(1).disable_module!('approvals')

    get '/issues/1'

    assert_select '#approval-panel', 0
  end

  def test_assets_only_on_issue_pages
    log_user('jsmith', 'jsmith')

    get '/issues/1'
    assert_select 'link[href*="plugin_assets/approvals/approvals"]'
    assert_select 'script[src*="plugin_assets/approvals/approvals"]'

    get '/projects/ecookbook'
    assert_select 'link[href*="plugin_assets/approvals/approvals"]', 0
  end

  private

  # log_user needs a logged-out session, so leave the previous user first
  def switch_user(login, password)
    post '/logout'
    log_user(login, password)
  end

  def post_new_ticket(extra)
    post '/projects/ecookbook/issues', params: {
      issue: { subject: 'Needs a second pair of eyes', tracker_id: 1, priority_id: 5 }.merge(extra)
    }
  end

  def ask(issue_id, approver_ids)
    post "/issues/#{issue_id}/approvals", params: { approver_ids: approver_ids }, xhr: true
  end
end
