# frozen_string_literal: true

module Approvals
  # "My approvals" in the top bar and the My page block: open tickets waiting on the current user, in
  # active projects. The link opens the plain issue list with the same filters, so it can be changed or saved.
  module MyApprovals
    FILTER = IssueQueryPatch::FILTER
    COLUMNS = %w[project tracker approval subject].freeze
    # A literal, not Project::STATUS_ACTIVE: models are not loaded yet when init.rb registers the menu.
    # Not frozen: the menu renderer rewrites :controller in place.
    URL = {
      controller: 'issues', action: 'index', set_filter: 1,
      f: ['status_id', FILTER, 'project.status', ''],
      op: { 'status_id' => 'o', FILTER => '=', 'project.status' => '=' },
      v: { FILTER => ['me'], 'project.status' => ['1'] },
      c: COLUMNS, sort: 'updated_on:desc'
    }

    def self.query(name: nil)
      query = IssueQuery.new(name: name || '_', user: User.current)
      query.add_filter FILTER, '=', ['me']
      query.add_filter 'project.status', '=', [Project::STATUS_ACTIVE.to_s]
      query
    end

    def self.visible?
      User.current.logged? && User.current.allowed_to?(:view_approvals, nil, global: true)
    end

    # "My approvals (3)", or "My approvals" when nothing waits. One count query per page.
    def self.caption
      query = self.query
      count = query.filters.key?(FILTER) ? query.issue_count : 0
      label = I18n.t(:label_approvals_mine)
      count.positive? ? "#{label} (#{count})" : label
    end
  end
end
