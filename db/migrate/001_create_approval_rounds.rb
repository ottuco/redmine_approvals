# frozen_string_literal: true

class CreateApprovalRounds < ActiveRecord::Migration[6.1]
  def change
    create_table :approval_rounds do |t|
      t.integer :issue_id, null: false
      t.integer :requester_id, null: false
      t.integer :number, null: false, default: 1
      t.string :state, null: false, default: 'pending'
      t.timestamps
    end
    add_index :approval_rounds, :issue_id
  end
end
