# frozen_string_literal: true

class CreateApprovalProjectSettings < ActiveRecord::Migration[6.1]
  def change
    create_table :approval_project_settings do |t|
      t.integer :project_id, null: false
      t.boolean :default_on, null: false, default: false
      t.text :default_approver_ids
      t.text :locked_status_ids
      t.integer :approved_status_id
    end
    add_index :approval_project_settings, :project_id, unique: true
  end
end
