# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalSettingsTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows

  def setup
    Role.find(1).add_permission!(:manage_approvals)
    enable_approvals(Project.find(1))
  end

  def test_manager_saves_settings
    log_user('jsmith', 'jsmith')

    patch '/projects/ecookbook/approval_settings', params: {
      default_on: '1', default_approver_ids: ['', '2', '3'],
      locked_status_ids: ['', '5'], approved_status_id: '3'
    }

    assert_redirected_to '/projects/ecookbook/settings/approvals'
    setting = ApprovalProjectSetting.for(Project.find(1))
    assert setting.default_on
    assert_equal [2, 3], setting.default_approvers.map(&:id)
    assert_equal [5], setting.locked_statuses.map(&:id)
    assert_equal 3, setting.approved_status.id
  end

  def test_blank_approved_status_clears_it
    enable_approvals(Project.find(1), approved_status: 3)
    log_user('jsmith', 'jsmith')

    patch '/projects/ecookbook/approval_settings', params: { approved_status_id: '' }

    assert_nil ApprovalProjectSetting.for(Project.find(1)).approved_status
    assert_not ApprovalProjectSetting.for(Project.find(1)).default_on
  end

  def test_settings_tab_shows_form_for_manager
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/settings/approvals'

    assert_response :success
    assert_select 'form[action=?]', '/projects/ecookbook/approval_settings'
    assert_select 'select#approved_status_id option[value=""]'
  end

  # The default approvers list offers the same people as the ticket form: members whose role cannot act
  # on approvals (bots, for example) are not offered, but a saved default that no longer qualifies is
  # still shown so it can be removed.
  def test_default_approvers_offer_only_who_can_approve
    Role.find(1).add_permission!(:view_approvals) # jsmith (2) is Manager; dlopper (3) is Developer, without it
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/settings/approvals'

    assert_select '#approval_settings_form .approval-add option[value="2"]', 1
    assert_select '#approval_settings_form .approval-add option[value="3"]', 0

    enable_approvals(Project.find(1), approvers: [3])
    get '/projects/ecookbook/settings/approvals'

    assert_select '#approval_settings_form input[name=?][value="3"]', 'default_approver_ids[]'
  end

  # manage_approvals is the only permission of this role: it must be enough to open the settings page
  # (core's projects#settings) and save the tab; edit_project and the like are not needed.
  def test_manage_approvals_alone_opens_the_tab_and_saves
    role = Role.create!(name: 'Approvals manager', permissions: %i[view_issues manage_approvals])
    Member.find_by!(project_id: 1, user_id: 3).update!(role_ids: [role.id])
    log_user('dlopper', 'foo')

    get '/projects/ecookbook/settings/approvals'

    assert_response :success
    assert_select '#tab-approvals'
    assert_select 'form#approval_settings_form'
    patch '/projects/ecookbook/approval_settings', params: { default_on: '1', locked_status_ids: ['', '5'] }
    assert_redirected_to '/projects/ecookbook/settings/approvals'
    assert ApprovalProjectSetting.for(Project.find(1)).default_on
  end

  def test_settings_tab_uses_the_picker_and_checkboxes
    enable_approvals(Project.find(1), approvers: [3], locked: [5])
    Role.find(1).add_permission!(:view_approvals) # jsmith (2) can approve, so is offered
    log_user('jsmith', 'jsmith')

    get '/projects/ecookbook/settings/approvals'

    assert_response :success
    assert_select 'form#approval_settings_form .approval-picker[data-field=?]', 'default_approver_ids[]' do
      assert_select '.approval-tags .approval-tag input[type=hidden][name=?][value="3"]', 'default_approver_ids[]'
      assert_select '.approval-add option[value="3"]', 0
      assert_select '.approval-add option[value="2"]'
    end
    assert_select 'form#approval_settings_form select[multiple]', 0
    assert_select 'input[type=checkbox][name=?]', 'locked_status_ids[]', IssueStatus.count
    assert_select 'input[type=checkbox][name=?][value="5"][checked]', 'locked_status_ids[]'
    assert_select 'input[type=checkbox][name=?][value="1"]:not([checked])', 'locked_status_ids[]'
    # the picker needs its script and styles on the settings page
    assert_select 'script[src*="plugin_assets/approvals/approvals"]'
    assert_select 'link[href*="plugin_assets/approvals/approvals"]'
  end

  def test_the_new_controls_save_the_same_values
    log_user('jsmith', 'jsmith')

    patch '/projects/ecookbook/approval_settings', params: {
      default_approver_ids: ['', '3', '2'], locked_status_ids: %w[1 5]
    }

    setting = ApprovalProjectSetting.for(Project.find(1))
    assert_equal [3, 2], setting.default_approvers.map(&:id)
    assert_equal [1, 5], setting.locked_statuses.map(&:id).sort
  end

  def test_unticking_every_locked_status_clears_them
    enable_approvals(Project.find(1), locked: [5])
    log_user('jsmith', 'jsmith')

    patch '/projects/ecookbook/approval_settings', params: { locked_status_ids: [''] }

    assert_empty ApprovalProjectSetting.for(Project.find(1)).locked_status_ids
  end

  def test_settings_tab_hidden_without_permission
    log_user('dlopper', 'foo')

    get '/projects/ecookbook/settings'

    assert_select '#tab-approvals', 0
  end

  def test_subproject_inherits_parent_settings
    enable_approvals(Project.find(1), locked: [5], approvers: [2])
    sub = Project.find(3)
    assert_equal 1, sub.parent_id
    sub.enable_module!('approvals')

    setting = ApprovalProjectSetting.for(sub.reload)

    assert_equal 1, setting.project_id
    assert_equal [5], setting.locked_status_ids
  end

  def test_subproject_own_row_wins
    enable_approvals(Project.find(1), locked: [5])
    enable_approvals(Project.find(3), locked: [1])

    assert_equal [1], ApprovalProjectSetting.for(Project.find(3)).locked_status_ids
  end

  def test_module_off_means_no_settings
    Project.find(1).disable_module!('approvals')

    assert_nil ApprovalProjectSetting.for(Project.find(1).reload)
  end

  def test_default_approvers_skip_inactive_users
    User.find(3).update_column(:status, User::STATUS_LOCKED)
    enable_approvals(Project.find(1), approvers: [2, 3])

    assert_equal [2], ApprovalProjectSetting.for(Project.find(1)).default_approvers.map(&:id)
  end

  def test_developer_cannot_save
    log_user('dlopper', 'foo')

    patch '/projects/ecookbook/approval_settings', params: { default_on: '1' }

    assert_response :forbidden
    assert_not ApprovalProjectSetting.for(Project.find(1)).default_on
  end

  def test_issue_destroy_removes_rounds
    round = ApprovalRound.create!(issue_id: 1, requester_id: 2, number: 1)
    round.approvers.create!(user_id: 2, position: 1)
    round.approvers.create!(user_id: 3, position: 2)
    assert_equal round, Issue.find(1).approval_round

    Issue.find(1).destroy

    assert_equal 0, ApprovalRound.count
    assert_equal 0, ApprovalApprover.count
  end

  def test_round_progress_and_waiting_on
    round = ApprovalRound.create!(issue_id: 1, requester_id: 2, number: 1)
    round.approvers.create!(user_id: 2, position: 1, state: 'approved')
    round.approvers.create!(user_id: 3, position: 2)
    round.approvers.create!(user_id: 1, position: 3, state: 'replaced')

    assert_equal [1, 2], round.progress
    assert_equal User.find(3), round.waiting_on
  end
end
