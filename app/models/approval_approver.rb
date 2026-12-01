# frozen_string_literal: true

class ApprovalApprover < ApplicationRecord
  STATES = %w[pending approved rejected replaced].freeze

  belongs_to :round, class_name: 'ApprovalRound', inverse_of: :approvers
  belongs_to :user

  validates :state, inclusion: { in: STATES }
end
