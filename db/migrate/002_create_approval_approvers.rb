# frozen_string_literal: true

class CreateApprovalApprovers < ActiveRecord::Migration[6.1]
  def change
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
  end
end
