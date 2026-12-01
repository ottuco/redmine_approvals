# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalQueryTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  FILTER = 'f[]=approval_waiting_on&op[approval_waiting_on]=%<op>s&v[approval_waiting_on][]=%<value>s'

  # Issue 1: jsmith asked [jsmith, dlopper], so dlopper (3) is waited on, 1 of 2 done.
  # Issue 2: jsmith asked [jsmith, rhill], so rhill (4) is waited on.
  # Issue 3: jsmith asked only himself, so it is approved on the spot.
  def setup
    super
    enable_approvals(Project.find(1))
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    Member.create!(project_id: 1, user_id: 4, role_ids: [2])
    jsmith = User.find(2)
    { 1 => [2, 3], 2 => [2, 4], 3 => [2] }.each do |issue_id, approvers|
      Approvals::Flow.new(Issue.find(issue_id), jsmith).start(approvers)
    end
  end

  def test_filter_me
    log_user('dlopper', 'foo')

    get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"

    assert_response :success
    assert_equal [1], listed_ids
  end

  def test_filter_by_user_id
    log_user('dlopper', 'foo')

    get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 4)}"

    assert_equal [2], listed_ids
  end

  def test_filter_not_waiting_on_also_returns_issues_without_a_round
    log_user('dlopper', 'foo')

    get "/issues?set_filter=1&status_id=*&f[]=project_id&op[project_id]=%3D&v[project_id][]=1&#{format(FILTER, op: '!', value: 'me')}"

    assert_response :success
    assert_not_includes listed_ids, 1
    assert_includes listed_ids, 2 # waits on somebody else
    assert_includes listed_ids, 3 # approved
    assert_includes listed_ids, 7 # never had a round
  end

  def test_filter_only_looks_at_the_latest_round
    Approvals::Flow.new(Issue.find(1), User.find(2)).cancel
    Approvals::Flow.new(Issue.find(1), User.find(2)).start([2, 4])
    log_user('dlopper', 'foo')

    get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"

    assert_empty listed_ids
  end

  def test_filter_is_not_offered_without_view_permission
    Role.find(2).remove_permission!(:view_approvals)
    log_user('dlopper', 'foo')

    get '/issues?set_filter=1'

    assert_response :success
    assert_no_match(/approval_waiting_on/, response.body)
    assert_no_match(/approval/i, response.body.scan(%r{<option value="approval[^<]*</option>}).join)
  end

  def test_filter_finds_nothing_in_a_project_without_view_permission
    Role.find(2).remove_permission!(:view_approvals)
    enable_approvals(Project.find(5)) # so the filter is still offered, through another project
    Role.find(3).add_permission!(:view_approvals)
    Member.create!(project_id: 5, user_id: 3, role_ids: [3])
    log_user('dlopper', 'foo')

    get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"

    assert_empty listed_ids
  end

  def test_column_shows_progress
    log_user('dlopper', 'foo')

    get '/issues?set_filter=1&c[]=subject&c[]=approval&status_id=*'

    assert_response :success
    assert_equal 'Waiting on Dave Lopper · 1/2', cell(1)
    assert_equal 'Waiting on Robert Hill · 1/2', cell(2)
    assert_equal 'Approved', cell(3)
    assert_equal '', cell(4)
  end

  def test_column_shows_rejected
    Approvals::Flow.new(Issue.find(1), User.find(3)).reject('no')
    log_user('dlopper', 'foo')

    get '/issues?set_filter=1&c[]=subject&c[]=approval&status_id=*'

    assert_equal 'Rejected', cell(1)
  end

  def test_column_is_empty_without_view_permission
    Role.find(2).remove_permission!(:view_approvals)
    log_user('dlopper', 'foo')

    get '/issues?set_filter=1&c[]=subject&c[]=approval&status_id=*'

    assert_response :success
    assert_select 'table.issues td.approval', false
  end

  def test_column_is_not_sortable
    log_user('dlopper', 'foo')

    get '/issues?set_filter=1&c[]=subject&c[]=approval&sort=approval&status_id=*'

    assert_response :success
    assert_select 'table.issues th a.sort', text: /Approval/, count: 0
  end

  def test_my_page_block
    user = User.find(3)
    user.pref.my_page_layout = { 'top' => ['approvals_waiting'] }
    user.pref.save!
    log_user('dlopper', 'foo')

    get '/my/page'

    assert_response :success
    assert_select '#block-approvals_waiting h3', text: /Waiting for my approval/
    assert_select '#block-approvals_waiting a[href=?]', '/issues/1'
    assert_select '#block-approvals_waiting a[href=?]', '/issues/2', false
    assert_select '#block-approvals_waiting h3 a[href*=?]', 'approval_waiting_on'
  end

  # Counted on a warm request: the first one after login does one-off lookups (settings, roles, ...).
  # The column must not add a query per issue.
  def test_my_page_block_is_empty_without_view_permission
    Role.find(2).remove_permission!(:view_approvals)
    user = User.find(3)
    user.pref.my_page_layout = { 'top' => ['approvals_waiting'] }
    user.pref.save!
    log_user('dlopper', 'foo')

    get '/my/page'

    assert_response :success
    assert_select '#block-approvals_waiting h3', text: /Waiting for my approval/
    assert_select '#block-approvals_waiting p.nodata'
    assert_select '#block-approvals_waiting a[href^=?]', '/issues/', false
    assert_select '#block-approvals_waiting h3 a', false
  end

  # Allowed projects are resolved in one query, not one per project.
  def test_column_query_count_does_not_grow_with_projects
    [3, 5].each do |id|
      enable_approvals(Project.find(id))
      Member.create!(project_id: id, user_id: 3, role_ids: [2])
    end
    [1, 3, 5].each { |id| Issue.generate!(project_id: id, tracker_id: 1, subject: "Spread #{id}", author: User.find(2)) }
    log_user('dlopper', 'foo')
    path = '/issues?set_filter=1&per_page=100&status_id=*&f[]=project_id&op[project_id]==&c[]=subject'
    get "#{path}&v[project_id][]=1&c[]=approval" # warm the caches

    delta = lambda do |projects|
      scope = projects.map { |id| "&v[project_id][]=#{id}" }.join
      with = count_queries { get "#{path}#{scope}&c[]=approval" }
      assert_select 'td.approval', minimum: 1 if projects.size > 1
      without = count_queries { get "#{path}#{scope}" }
      with - without
    end

    assert_equal delta.call([1]), delta.call([1, 3, 5])
  end

  def test_query_count_bounded
    log_user('dlopper', 'foo')
    path = '/issues?set_filter=1&per_page=100&status_id=*'
    column = "#{path}&c[]=subject&c[]=approval"
    add_rounds(5)
    get column # warm the caches
    with_five = count_queries { get column }
    add_rounds(20)
    without = count_queries { get "#{path}&c[]=subject" }
    with_twenty_five = count_queries { get column }

    assert_response :success
    assert_equal 'Waiting on Robert Hill · 1/3', cell(Issue.where(subject: 'Bulk 24').first.id)
    assert_equal with_five, with_twenty_five, 'queries grow with the number of issues'
    assert_operator with_twenty_five, :<, 40
    assert_operator with_twenty_five - without, :<=, 8
  end

  private

  def add_rounds(count)
    jsmith = User.find(2)
    base = Issue.where('subject LIKE ?', 'Bulk %').count
    count.times do |i|
      issue = Issue.generate!(project_id: 1, tracker_id: 1, subject: "Bulk #{base + i}", author: jsmith)
      round = ApprovalRound.create!(issue: issue, requester: jsmith, number: 1)
      [3, 4, 1].each_with_index do |uid, pos|
        round.approvers.create!(user_id: uid, position: pos + 1, state: pos.zero? ? 'approved' : 'pending')
      end
    end
  end

  # SQL statements run by the block, without schema lookups and cache hits.
  def count_queries
    count = 0
    counter = lambda do |*, payload|
      count += 1 unless %w[SCHEMA CACHE].include?(payload[:name]) || payload[:cached]
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield }
    count
  end

  def listed_ids
    css_select('table.issues tr.issue').map { |tr| tr['id'].delete_prefix('issue-').to_i }.sort
  end

  def cell(issue_id)
    css_select("tr#issue-#{issue_id} td.approval").first&.text.to_s.strip
  end
end
