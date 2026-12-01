# frozen_string_literal: true

module Approvals
  # Adds the "Approvals" tab to project settings for users who can manage approvals.
  module ProjectsHelperPatch
    def project_settings_tabs
      tabs = super
      if @project&.module_enabled?(:approvals) && User.current.allowed_to?(:manage_approvals, @project)
        tabs << { name: 'approvals', action: :manage_approvals, partial: 'approval_settings/tab',
                  label: :label_approvals }
      end
      tabs
    end
  end
end
