# frozen_string_literal: true

module Approvals
  # The "Waiting for approval from" filter and the "Approval" column of the issue list. The column
  # only shows what #load_rounds put on the issue; no query per row.
  module IssueQueryPatch
    FILTER = 'approval_waiting_on'

    def issues(options = {})
      list = super
      IssueQueryPatch.load_rounds(list) if has_column?(:approval)
      list
    end

    def available_columns
      columns = super
      if columns.none? { |c| c.name == :approval } && approvals_visible?
        # Built here, not as a QueryColumn subclass: production loads this file before QueryColumn exists.
        # Its text comes from Issue#approval (IssuePatch), so the list, CSV and PDF read the same.
        columns << QueryColumn.new(:approval, caption: :label_approvals_title)
      end
      columns
    end

    # The latest round of each listed issue, with approvers and users, in three queries.
    # Issues of projects where the user may not view approvals get none (one query for all projects).
    def self.load_rounds(issues)
      allowed = Project.where(id: issues.map(&:project_id).uniq)
                       .where(Project.allowed_to_condition(User.current, :view_approvals)).pluck(:id)
      ids = issues.select { |i| allowed.include?(i.project_id) }.map(&:id)
      latest = ApprovalRound.where(issue_id: ids).order(:number).to_a.index_by(&:issue_id)
      ActiveRecord::Associations::Preloader.new(records: latest.values, associations: { approvers: :user }).call
      issues.each { |issue| issue.listed_approval_round = latest[issue.id] }
    end

    # Issues whose latest round is pending and is waiting on one of the values: any pending approver
    # when the round is "all at once", the first pending approver (by position) when it is "one at a
    # time". "me" is the current user. "!" also matches issues that have no round.
    # One nested subquery with a CASE on the round's mode, plain SQL for MySQL and SQLite.
    def sql_for_approval_waiting_on_field(_field, operator, value)
      ids = value.map { |v| (v == 'me' ? User.current.id : v).to_i }.join(',').presence || 'NULL'
      rounds = ApprovalRound.table_name
      approvers = ApprovalApprover.table_name
      pending = "FROM #{approvers} a WHERE a.round_id = r.id AND a.state = 'pending'"
      any_pending = "EXISTS (SELECT 1 #{pending} AND a.user_id IN (#{ids}))"
      first_pending = "(SELECT a.user_id #{pending} ORDER BY a.position, a.id LIMIT 1) IN (#{ids})"
      waiting = "SELECT r.issue_id FROM #{rounds} r" \
                " INNER JOIN #{Issue.table_name} ON #{Issue.table_name}.id = r.issue_id" \
                " INNER JOIN #{Project.table_name} ON #{Project.table_name}.id = #{Issue.table_name}.project_id" \
                " WHERE r.state = 'pending'" \
                " AND r.number = (SELECT MAX(r2.number) FROM #{rounds} r2 WHERE r2.issue_id = r.issue_id)" \
                " AND CASE WHEN r.mode = 'parallel' THEN #{any_pending} ELSE #{first_pending} END" \
                " AND (#{Project.allowed_to_condition(User.current, :view_approvals)})"
      "#{Issue.table_name}.id #{operator == '!' ? 'NOT IN' : 'IN'} (#{waiting})"
    end

    protected

    def initialize_available_filters
      super
      return unless approvals_visible?

      add_available_filter(FILTER, type: :list, values: lambda {
        mine = User.current.logged? ? [["<< #{l(:label_me)} >>", 'me']] : []
        mine + users.select(&:active?).sort_by(&:name).map { |u| [u.name, u.id.to_s] }
      })
    end

    private

    def approvals_visible?
      User.current.allowed_to?(:view_approvals, project, global: true)
    end
  end
end
