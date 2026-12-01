# frozen_string_literal: true

class AddUniqueIndexToApprovalRounds < ActiveRecord::Migration[6.1]
  def change
    add_index :approval_rounds, %i[issue_id number], unique: true, name: 'idx_approval_rounds_issue_number'
  end
end
