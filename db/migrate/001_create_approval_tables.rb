# frozen_string_literal: true

# The plugin's three tables. A round is one request for approval on a ticket; each approver is a row
# of it. mode (sequential: one at a time, parallel: all at once) is copied from the project setting
# when a round starts, so changing the setting never changes a running round.
class CreateApprovalTables < ActiveRecord::Migration[6.1]
  def change
    create_table :approval_rounds do |t|
      t.integer :issue_id, null: false
      t.integer :requester_id, null: false
      t.integer :number, null: false, default: 1
      t.string :state, null: false, default: 'pending'
      t.string :mode, null: false, default: 'sequential'
      t.timestamps
    end
    add_index :approval_rounds, %i[issue_id number], unique: true, name: 'idx_approval_rounds_issue_number'

    create_table :approval_approvers do |t|
      t.integer :round_id, null: false
      t.integer :user_id, null: false
      t.integer :position, null: false, default: 1
      t.string :state, null: false, default: 'pending'
      t.datetime :decided_at
      t.text :reason
      t.integer :replaced_by_id
    end
    add_index :approval_approvers, :round_id

    create_table :approval_project_settings do |t|
      t.integer :project_id, null: false
      t.boolean :default_on, null: false, default: false
      t.text :default_approver_ids
      t.text :locked_status_ids
      t.integer :approved_status_id
      t.string :approval_mode, null: false, default: 'sequential'
    end
    add_index :approval_project_settings, :project_id, unique: true
  end
end
