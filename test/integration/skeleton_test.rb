# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class SkeletonTest < Redmine::IntegrationTest
  def test_plugin_registered
    assert Redmine::Plugin.find(:approvals)
  end

  def test_module_permissions
    # modules_permissions also returns the core permissions that belong to no module
    permissions = Redmine::AccessControl.modules_permissions(['approvals'])
    names = permissions.select { |p| p.project_module.to_s == 'approvals' }.map(&:name)
    assert_equal %i[view_approvals request_approvals manage_approvals], names
  end

  def test_enable_approvals_turns_module_on
    project = Project.find(1)
    project.disable_module!('approvals')
    assert_not project.reload.module_enabled?('approvals')

    enable_approvals(project)
    assert project.reload.module_enabled?('approvals')
  end
end
