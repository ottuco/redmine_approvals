# frozen_string_literal: true

# "Approval order" of a project (sequential: one at a time, parallel: all at once). A round copies
# the project's value when it starts, so changing the setting never changes a running round.
class AddApprovalMode < ActiveRecord::Migration[6.1]
  def change
    add_column :approval_project_settings, :approval_mode, :string, null: false, default: 'sequential'
    add_column :approval_rounds, :mode, :string, null: false, default: 'sequential'
  end
end
