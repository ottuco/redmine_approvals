# frozen_string_literal: true

module Approvals
  class Hooks < Redmine::Hook::ViewListener
    render_on :view_issues_show_details_bottom, partial: 'approvals/panel'
    render_on :view_issues_form_details_bottom, partial: 'approvals/form_switch'

    ISSUE_ACTIONS = %w[show new create edit update].freeze

    # Assets load on the ticket page and the ticket forms only.
    def view_layouts_base_html_head(context = {})
      controller = context[:controller]
      return '' unless controller.is_a?(IssuesController) && ISSUE_ACTIONS.include?(controller.action_name)

      stylesheet_link_tag('approvals', plugin: 'approvals') +
        javascript_include_tag('approvals', plugin: 'approvals')
    end
  end
end
