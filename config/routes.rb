# frozen_string_literal: true

Rails.application.routes.draw do
  patch 'projects/:project_id/approval_settings', to: 'approval_settings#update', as: :project_approval_settings
  post 'issues/:issue_id/approvals', to: 'approvals#create', as: :issue_approvals
  %w[approve reject ask_again swap add remove reorder cancel].each do |action|
    post "issues/:issue_id/approvals/#{action}", to: "approvals##{action}", as: "#{action}_issue_approvals"
  end
end
