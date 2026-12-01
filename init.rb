# frozen_string_literal: true

Redmine::Plugin.register :approvals do
  name 'Approvals'
  author 'Ottu'
  url 'https://github.com/ottuco/redmine_approvals'
  author_url 'https://ottu.com'
  description 'Ticket approvals: inline approve/reject, status locks, notifications.'
  version '1.0.0'
  requires_redmine version_or_higher: '6.1.0'
  settings default: { 'mattermost_url' => '', 'mattermost_token_file' => '' }, partial: 'settings/approvals'

  project_module :approvals do
    permission :view_approvals, { approvals: %i[approve reject swap add remove reorder cancel] }, read: true
    permission :request_approvals, { approvals: %i[create ask_again] }
    # projects: :settings opens the project settings page the tab lives in (as core's manage_repository does)
    permission :manage_approvals, { approval_settings: [:update], projects: :settings }
  end
end

require_relative 'lib/approvals/projects_helper_patch'
require_relative 'lib/approvals/mattermost'
require_relative 'lib/approvals/notifier'
require_relative 'lib/approvals/flow'
require_relative 'lib/approvals/hooks'
require_relative 'lib/approvals/issue_patch'
require_relative 'lib/approvals/issue_query_patch'
require_relative 'lib/approvals/my_approvals'

Redmine::MenuManager.map :top_menu do |menu|
  menu.push :my_approvals, Approvals::MyApprovals::URL, after: :my_page,
            caption: proc { Approvals::MyApprovals.caption }, if: proc { Approvals::MyApprovals.visible? }
end

Rails.application.config.after_initialize do
  unless ProjectsHelper < Approvals::ProjectsHelperPatch
    ProjectsHelper.prepend(Approvals::ProjectsHelperPatch)
  end
  Issue.prepend(Approvals::IssuePatch) unless Issue < Approvals::IssuePatch
  IssueQuery.prepend(Approvals::IssueQueryPatch) unless IssueQuery < Approvals::IssueQueryPatch
end
