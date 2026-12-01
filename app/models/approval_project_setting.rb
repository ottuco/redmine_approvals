# frozen_string_literal: true

class ApprovalProjectSetting < ApplicationRecord
  # sequential: approvers are asked one after another, in list order. parallel: all are asked together.
  MODES = %w[sequential parallel].freeze

  belongs_to :project

  serialize :default_approver_ids, type: Array, coder: JSON
  serialize :locked_status_ids, type: Array, coder: JSON

  validates :approval_mode, inclusion: { in: MODES }

  before_validation :clean_id_lists

  # Settings that apply to a project: its own row, else the nearest ancestor's.
  # nil when the approvals module is off for the project.
  def self.for(project)
    return nil unless project.module_enabled?(:approvals)

    ids = project.self_and_ancestors.reverse.map(&:id)
    rows = where(project_id: ids).index_by(&:project_id)
    ids.each { |id| return rows[id] if rows[id] }
    nil
  end

  def parallel?
    approval_mode == 'parallel'
  end

  def default_approvers
    users = User.active.where(id: default_approver_ids).index_by(&:id)
    default_approver_ids.filter_map { |id| users[id] }
  end

  def locked_statuses
    IssueStatus.where(id: locked_status_ids).sorted.to_a
  end

  def approved_status
    approved_status_id && IssueStatus.find_by(id: approved_status_id)
  end

  private

  def clean_id_lists
    self.default_approver_ids = Array(default_approver_ids).map(&:to_i).reject(&:zero?).uniq
    self.locked_status_ids = Array(locked_status_ids).map(&:to_i).reject(&:zero?).uniq
  end
end
