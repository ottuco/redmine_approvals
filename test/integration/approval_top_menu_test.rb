# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The "My approvals" link in the top bar: the tickets waiting on me, with their count.
class ApprovalTopMenuTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  LINK = '#top-menu a.my-approvals'

  # Issue 1: jsmith asked [jsmith, dlopper], so dlopper (3) is waited on.
  # Issue 2: jsmith asked [jsmith, rhill], so rhill (4) is waited on.
  def setup
    super
    enable_approvals(Project.find(1))
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    Member.create!(project_id: 1, user_id: 4, role_ids: [2])
    jsmith = User.find(2)
    { 1 => [2, 3], 2 => [2, 4] }.each do |issue_id, approvers|
      Approvals::Flow.new(Issue.find(issue_id), jsmith).start(approvers)
    end
  end

  def test_link_shows_my_count_and_opens_my_list
    log_user('dlopper', 'foo')

    get '/my/page'

    assert_select LINK, text: 'My approvals (1)'
    href = css_select(LINK).first['href']
    get href

    assert_response :success
    assert_equal [1], css_select('table.issues tr.issue').map { |tr| tr['id'].delete_prefix('issue-').to_i }
    assert_select 'table.issues td.approval', count: 1
  end

  def test_link_without_count_when_nothing_waits_on_me
    log_user('jsmith', 'jsmith')

    get '/my/page'

    assert_select LINK, text: 'My approvals'
  end

  def test_closed_project_is_not_counted
    Project.find(1).close
    log_user('dlopper', 'foo')

    get '/my/page'

    assert_select LINK, text: 'My approvals'
  end

  def test_no_link_without_the_permission
    [1, 2].each { |id| Role.find(id).remove_permission!(:view_approvals) }
    log_user('jsmith', 'jsmith')

    get '/my/page'

    assert_response :success
    assert_select LINK, count: 0
  end

  def test_no_link_when_logged_out
    get '/projects'

    assert_response :success
    assert_select LINK, count: 0
  end
end
