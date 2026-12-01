# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Who can be picked as an approver: someone who can act on approvals and see the ticket.
class ApprovalCandidatesTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  # jsmith (2, Manager) can ask; dlopper (3, Developer) is a member who can see issues.
  def setup
    super
    enable_approvals(Project.find(1), locked: [5])
    Role.find(1).add_permission!(:request_approvals)
    Role.find(1).add_permission!(:view_approvals)
  end

  def test_member_without_view_approvals_is_not_offered
    log_user('jsmith', 'jsmith')

    get '/issues/1'

    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="3"]', 0
    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="2"]', 1
  end

  def test_member_without_view_approvals_is_refused_on_ask
    log_user('jsmith', 'jsmith')

    post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true

    assert_response :unprocessable_entity
    assert_includes response.body, 'Pick at least one approver'
    assert_nil Issue.find(1).approval_round
  end

  def test_member_with_view_approvals_is_offered_and_can_act
    Role.find(2).add_permission!(:view_approvals)
    log_user('jsmith', 'jsmith')
    post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true
    assert_equal 3, Issue.find(1).approval_round.waiting_on.id

    post '/logout'
    log_user('dlopper', 'foo')
    post '/issues/1/approvals/approve', xhr: true

    assert_response :success
    assert_equal 'approved', Issue.find(1).approval_round.state
  end

  def test_swap_refuses_someone_without_view_approvals
    Role.find(2).add_permission!(:view_approvals)
    Member.create!(project_id: 1, user_id: 4, role_ids: [2])
    log_user('jsmith', 'jsmith')
    post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true
    Role.find(2).remove_permission!(:view_approvals) # still sees issues, but cannot act on approvals

    post '/issues/1/approvals/swap', params: { old_id: 3, new_id: 4 }, xhr: true

    assert_response :unprocessable_entity
    assert_equal 3, Issue.find(1).approval_round.waiting_on.id
  end

  def test_member_through_a_group_is_offered_and_can_act
    group = Group.create!(lastname: 'Finance approvers')
    group.users << User.find(4)
    Member.create!(principal: group, project_id: 1, role_ids: [1]) # Manager has view_approvals
    rhill = User.find(4)
    rhill.password = rhill.password_confirmation = 'group-pass-123'
    rhill.save!
    log_user('jsmith', 'jsmith')

    get '/issues/1'
    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="4"]', 1

    post '/issues/1/approvals', params: { approver_ids: %w[4] }, xhr: true
    assert_equal 4, Issue.find(1).approval_round.waiting_on.id

    post '/logout'
    log_user('rhill', 'group-pass-123')
    post '/issues/1/approvals/approve', xhr: true

    assert_response :success
    assert_equal 'approved', Issue.find(1).approval_round.state
  end

  def test_who_cannot_see_a_private_ticket_is_not_offered
    Role.find(2).add_permission!(:view_approvals)
    Issue.find(1).update_column(:is_private, true)
    log_user('jsmith', 'jsmith')

    get '/issues/1'
    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="3"]', 0

    post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true
    assert_response :unprocessable_entity
    assert_nil Issue.find(1).approval_round
  end

  def test_the_same_person_is_offered_on_a_public_ticket
    Role.find(2).add_permission!(:view_approvals)
    log_user('jsmith', 'jsmith')

    get '/issues/1'

    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="3"]', 1
  end

  def test_own_issues_role_sees_only_the_tickets_it_may_see
    Role.find(2).add_permission!(:view_approvals)
    Role.find(2).update!(issues_visibility: 'own')
    log_user('jsmith', 'jsmith')

    get '/issues/1'
    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="3"]', 0

    Issue.find(1).update_column(:assigned_to_id, 3)
    get '/issues/1'
    assert_select '#approval-panel form[data-action=ask] .approval-add option[value="3"]', 1
  end

  def test_the_page_asks_for_the_candidates_once
    Role.find(2).add_permission!(:view_approvals)
    log_user('jsmith', 'jsmith')
    post '/issues/1/approvals', params: { approver_ids: %w[3] }, xhr: true
    post '/logout'
    log_user('dlopper', 'foo')
    get '/issues/1' # warm

    # the members-with-the-permission query is the one the candidate list runs
    members_queries = 0
    sub = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
      members_queries += 1 if payload[:sql].include?('SELECT "members"."user_id" FROM "members" INNER JOIN "member_roles"')
    end
    get '/issues/1'
    ActiveSupport::Notifications.unsubscribe(sub)

    assert_select '#approval-panel form[data-action=approve]'
    assert_select '#approval-panel form[data-action=swap]'
    assert_equal 1, members_queries
  end
end
