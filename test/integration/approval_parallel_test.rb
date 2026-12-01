# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# "All at once" projects: everyone pending is asked together and any of them may approve first.
class ApprovalParallelTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  FILTER = 'f[]=approval_waiting_on&op[approval_waiting_on]=%<op>s&v[approval_waiting_on][]=%<value>s'

  # jsmith (2) is the requester; dlopper (3), rhill (4) approve; admin (1) is a spare approver.
  def setup
    super
    enable_approvals(Project.find(1), locked: [5], mode: 'parallel')
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    [1, 4].each { |id| Member.create!(project_id: 1, user_id: id, role_ids: [2]) }
    @posts = fake_mattermost
    ActionMailer::Base.deliveries.clear
  end

  def teardown
    unfake_mattermost
    super
  end

  def test_start_mails_and_dms_every_pending_approver_but_not_the_requester
    as('jsmith') { ask }

    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], approval_mails.flat_map(&:to).sort
    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], @posts.map(&:first).sort
    assert(approval_mails.all? { |m| m.subject.start_with?('[eCookbook - Bug #1] Approval needed:') })
  end

  def test_add_tells_the_new_approver_at_once
    as('jsmith') { ask(%w[3 4]) }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:add, person_id: 1) }

    assert_response :success
    assert_equal 'pending', round.approvers.find_by(user_id: 1).state
    assert_equal [1, 3, 4], round.waiting_on_users.map(&:id).sort
    assert_equal %w[admin@somenet.foo], approval_mails.flat_map(&:to)
    assert_equal %w[admin@somenet.foo], @posts.map(&:first)
    assert_equal 'Added Redmine Admin as approver', notes.last
  end

  def test_all_at_once_rounds_have_no_order_to_change
    as('jsmith') { ask }

    as('jsmith') { act(:reorder, order: %w[4 3]) }

    assert_response :unprocessable_entity
    assert_equal [2, 3, 4], round.approvers.map(&:user_id)
    get '/issues/1'
    assert_select '#approval-panel form[data-action=reorder]', 0
  end

  def test_the_round_keeps_the_mode_it_started_with
    as('jsmith') { ask }
    assert_equal 'parallel', round.mode

    enable_approvals(Project.find(1), locked: [5], mode: 'sequential')
    ActionMailer::Base.deliveries.clear
    as('rhill') { act(:approve) }

    assert_equal 'parallel', round.mode
    assert_equal 'pending', round.state
    assert_empty approval_mails, 'a running parallel round stays parallel'
    assert_equal [3], round.waiting_on_users.map(&:id)
  end

  def test_a_sequential_project_starts_sequential_rounds
    enable_approvals(Project.find(1), locked: [5], mode: 'sequential')

    as('jsmith') { ask }

    assert_equal 'sequential', round.mode
    assert_equal %w[dlopper@somenet.foo], approval_mails.flat_map(&:to)
  end

  # The ticket is assigned to someone who is not an approver: the assignee does not matter.
  def test_the_last_in_the_list_can_approve_first
    Issue.find(1).update_column(:assigned_to_id, 1)
    as('jsmith') { ask }

    as('rhill') { act(:approve) }

    assert_response :success
    assert_equal 'pending', round.state
    assert_equal({ 2 => 'approved', 3 => 'pending', 4 => 'approved' }, round.approvers.to_h { |a| [a.user_id, a.state] })
    assert_includes notes, 'Approved by Robert Hill (2 of 3)'
    assert_equal [3], round.waiting_on_users.map(&:id)
    assert_equal 1, Issue.find(1).assigned_to_id
  end

  def test_intermediate_approvals_notify_nobody
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('rhill') { act(:approve) }

    assert_empty ActionMailer::Base.deliveries
    assert_empty @posts
  end

  def test_the_round_completes_only_when_everyone_approved
    Issue.find(1).update_column(:assigned_to_id, 4)
    as('jsmith') { ask }
    as('rhill') { act(:approve) }
    assert_equal 'pending', round.state
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('dlopper') { act(:approve) }

    assert_equal 'approved', round.state
    assert_equal %w[jsmith@somenet.foo rhill@somenet.foo], approval_mails.flat_map(&:to).sort # requester and assignee
    assert_includes notes, 'Approved by Dave Lopper (3 of 3)'
  end

  def test_panel_pill_and_chips_list_everyone_pending
    as('jsmith') { ask }

    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel .approval-pill', text: 'Waiting on Dave Lopper, Robert Hill'
      assert_select '#approval-panel .approval-chip.approval-wait', 2
      assert_select '#approval-panel .approval-chip.approval-pend', 0
      assert_select '#approval-panel .approval-lock', /Closed unlock when approved/
    end

    as('rhill') { act(:approve) }

    assert_includes response.body, 'Waiting on Dave Lopper'
    assert_not_includes response.body, 'Waiting on Dave Lopper, Robert Hill'
  end

  def test_sequential_panel_still_highlights_only_the_first
    enable_approvals(Project.find(1), locked: [5], mode: 'sequential')
    as('jsmith') { ask }

    as('jsmith') do
      get '/issues/1'
      assert_select '#approval-panel .approval-pill', text: 'Waiting on Dave Lopper'
      assert_select '#approval-panel .approval-chip.approval-wait', 1
      assert_select '#approval-panel .approval-chip.approval-pend', 1
    end
  end

  def test_lock_message_lists_everyone_pending
    as('jsmith') { ask }

    put '/issues/1', params: { issue: { status_id: 5 } }

    assert_select '#errorExplanation', /Needs approval first: waiting on Dave Lopper, Robert Hill/
    assert_equal 1, Issue.find(1).status_id
  end

  def test_lock_message_for_a_ticket_born_with_the_switch_on_lists_all_asked
    WorkflowTransition.create!(role_id: 1, tracker_id: 1, old_status_id: 0, new_status_id: 5)
    as('jsmith') do
      post '/projects/ecookbook/issues', params: {
        issue: { subject: 'Born locked', tracker_id: 1, priority_id: 5, status_id: 5,
                 approval_requested: '1', approval_approver_ids: %w[2 3 4] }
      }
    end

    assert_select '#errorExplanation', /Needs approval first: waiting on Dave Lopper, Robert Hill/
  end

  def test_approve_box_has_no_next_field_while_others_are_pending
    as('jsmith') { ask }

    as('dlopper') do
      get '/issues/1'
      assert_select '#approval-panel form[data-action=approve]' do
        assert_select 'select#approval_next_id', 0
        assert_select '[data-approval-assign]', 0
      end
    end
  end

  def test_final_approve_box_offers_add_approver_and_assign_to
    as('jsmith') { ask }
    as('rhill') { act(:approve) }

    as('dlopper') do
      get '/issues/1'
      assert_select '#approval-panel form[data-action=approve]' do
        assert_select 'label[for=approval_next_id]', text: 'Add approver'
        assert_select 'select#approval_next_id option[value="1"]'
        assert_select 'select#approval_next_id option[value="4"]', 0
        assert_select '[data-approval-assign]'
      end
    end
  end

  def test_next_id_naming_a_pending_approver_changes_nothing
    as('jsmith') { ask }

    as('dlopper') { act(:approve, next_id: 4) }

    assert_response :success
    assert_equal [2, 3, 4], round.approvers.map(&:user_id)
    assert_equal [4], round.waiting_on_users.map(&:id)
  end

  def test_final_approval_can_add_an_approver_who_is_then_asked
    as('jsmith') { ask }
    as('rhill') { act(:approve) }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('dlopper') { act(:approve, next_id: 1) }

    assert_equal 'pending', round.state
    assert_equal [1], round.waiting_on_users.map(&:id)
    assert_equal [%w[admin@somenet.foo]], approval_mails.map(&:to)
    assert_equal ['admin@somenet.foo'], @posts.map(&:first)
  end

  def test_swap_tells_only_the_new_approver
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }

    assert_equal [%w[admin@somenet.foo]], ActionMailer::Base.deliveries.map(&:to)
    assert_equal [1, 4], round.waiting_on_users.map(&:id).sort
  end

  # All at once: everyone was asked, so the removed person is told; the others are asked already.
  def test_remove_tells_only_the_removed_person_and_drops_them_from_their_list
    as('jsmith') { ask(%w[3 4 1]) }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:remove, person_id: 3) }

    assert_equal [%w[dlopper@somenet.foo]], ActionMailer::Base.deliveries.map(&:to)
    assert_match(/No longer needs your approval/, ActionMailer::Base.deliveries.first.subject)
    assert_equal ['dlopper@somenet.foo'], @posts.map(&:first)
    assert_equal [1, 4], round.waiting_on_users.map(&:id).sort
    as('dlopper') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_empty listed_ids
    end
    as('rhill') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_equal [1], listed_ids
    end
  end

  def test_cancel_tells_everyone_still_asked_but_not_who_already_approved
    as('jsmith') { ask(%w[3 4 1]) }
    as('admin') { act(:approve) }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:cancel) }

    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], approval_mails.flat_map(&:to).sort
    assert(approval_mails.all? { |m| m.subject.include?('Approval cancelled:') })
    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], @posts.map(&:first).sort
  end

  def test_ask_again_after_a_rejection_asks_everyone_again
    as('jsmith') { ask }
    as('dlopper') { act(:reject, reason: 'No') }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { post '/issues/1/approvals/ask_again', params: { approver_ids: %w[2 3 4] }, xhr: true }

    assert_equal 2, round.number
    assert_equal 'parallel', round.mode
    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], approval_mails.flat_map(&:to).sort
  end

  def test_filter_matches_every_pending_approver_of_a_parallel_round
    as('jsmith') { ask }

    %w[dlopper rhill].each do |login|
      as(login) do
        get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
        assert_equal [1], listed_ids, login
      end
    end
    as('rhill') { act(:approve) }

    as('rhill') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_empty listed_ids
    end
    as('dlopper') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_equal [1], listed_ids
    end
  end

  def test_filter_mixes_parallel_and_sequential_rounds_in_one_list
    as('jsmith') { ask } # issue 1: parallel, dlopper and rhill
    enable_approvals(Project.find(1), locked: [5], mode: 'sequential')
    as('jsmith') { post '/issues/2/approvals', params: { approver_ids: %w[2 3 4] }, xhr: true } # first pending: dlopper

    as('rhill') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_equal [1], listed_ids
    end
    as('dlopper') do
      get "/issues?set_filter=1&#{format(FILTER, op: '=', value: 'me')}"
      assert_equal [1, 2], listed_ids
    end
    as('rhill') do
      get "/issues?set_filter=1&status_id=*&f[]=project_id&op[project_id]=%3D&v[project_id][]=1&#{format(FILTER, op: '!', value: 'me')}"
      assert_not_includes listed_ids, 1
      assert_includes listed_ids, 2
    end
  end

  def test_column_lists_everyone_pending_with_progress
    as('jsmith') { ask }

    as('dlopper') do
      get '/issues?set_filter=1&c[]=subject&c[]=approval&status_id=*'
      assert_equal 'Waiting on Dave Lopper, Robert Hill · 1/3', cell(1)
    end
    as('rhill') { act(:approve) }
    as('dlopper') do
      get '/issues?set_filter=1&c[]=subject&c[]=approval&status_id=*'
      assert_equal 'Waiting on Dave Lopper · 2/3', cell(1)
    end
  end

  def test_my_page_block_lists_tickets_for_any_pending_approver
    as('jsmith') { ask }
    user = User.find(4)
    user.pref.my_page_layout = { 'top' => ['approvals_waiting'] }
    user.pref.save!

    as('rhill') do
      get '/my/page'
      assert_select '#block-approvals_waiting a[href=?]', '/issues/1'
    end
  end

  def test_column_query_count_does_not_grow_with_issues
    path = '/issues?set_filter=1&per_page=100&status_id=*&c[]=subject&c[]=approval'
    log_user('dlopper', 'foo')
    add_rounds(5)
    get path # warm the caches
    with_five = count_queries { get path }
    add_rounds(20)
    with_twenty_five = count_queries { get path }

    assert_equal 'Waiting on Dave Lopper, Robert Hill, Redmine Admin · 1/4', cell(Issue.where(subject: 'Bulk 24').first.id)
    assert_equal with_five, with_twenty_five, 'queries grow with the number of issues'
  end

  def test_filter_query_count_does_not_grow_with_issues
    log_user('dlopper', 'foo')
    path = "/issues?set_filter=1&per_page=100&status_id=*&#{format(FILTER, op: '=', value: 'me')}"
    add_rounds(5)
    get path
    with_five = count_queries { get path }
    add_rounds(20)
    with_twenty_five = count_queries { get path }

    assert_equal 25, listed_ids.size
    assert_equal with_five, with_twenty_five
  end

  def test_settings_radio_saves_the_mode
    Role.find(1).add_permission!(:manage_approvals)
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/settings/approvals'
    assert_select 'input[type=radio][name=approval_mode][value=parallel][checked]'
    assert_select 'input[type=radio][name=approval_mode][value=sequential]:not([checked])'
    assert_select 'label', text: /One at a time \(in list order\)/
    assert_select 'label', text: /All at once \(everyone is asked together\)/

    patch '/projects/ecookbook/approval_settings', params: { approval_mode: 'sequential' }
    assert_equal 'sequential', ApprovalProjectSetting.for(Project.find(1)).approval_mode
    get '/projects/ecookbook/settings/approvals'
    assert_select 'input[type=radio][name=approval_mode][value=sequential][checked]'

    patch '/projects/ecookbook/approval_settings', params: { approval_mode: 'parallel' }
    assert_equal 'parallel', ApprovalProjectSetting.for(Project.find(1)).approval_mode
  end

  def test_saving_without_a_mode_or_with_a_bad_one_keeps_it
    Role.find(1).add_permission!(:manage_approvals)
    log_user('jsmith', 'jsmith')

    patch '/projects/ecookbook/approval_settings', params: { default_on: '1' }
    assert_equal 'parallel', ApprovalProjectSetting.for(Project.find(1)).approval_mode

    patch '/projects/ecookbook/approval_settings', params: { approval_mode: 'bogus' }
    assert_equal 'parallel', ApprovalProjectSetting.for(Project.find(1)).approval_mode
  end

  def test_new_settings_default_to_one_at_a_time
    assert_equal 'sequential', ApprovalProjectSetting.new.approval_mode
  end

  private

  def as(login)
    post '/logout'
    log_user(login, %w[dlopper rhill].include?(login) ? 'foo' : login)
    yield
  end

  def ask(ids = %w[2 3 4])
    post '/issues/1/approvals', params: { approver_ids: ids }, xhr: true
  end

  def act(name, params = {})
    post "/issues/1/approvals/#{name}", params: params, xhr: true
  end

  def round
    Issue.find(1).approval_round
  end

  def notes
    Issue.find(1).journals.reorder(:id).map(&:notes)
  end

  def redmine_mails
    ActionMailer::Base.deliveries.select { |m| m.message_id =~ /redmine\.(journal|issue)-/ }
  end

  def approval_mails
    ActionMailer::Base.deliveries - redmine_mails
  end

  def add_rounds(count)
    jsmith = User.find(2)
    base = Issue.where('subject LIKE ?', 'Bulk %').count
    count.times do |i|
      issue = Issue.generate!(project_id: 1, tracker_id: 1, subject: "Bulk #{base + i}", author: jsmith)
      round = ApprovalRound.create!(issue: issue, requester: jsmith, number: 1, mode: 'parallel')
      [2, 3, 4, 1].each_with_index do |uid, pos|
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
