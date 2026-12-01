# frozen_string_literal: true

# Demo data for the Playwright end-to-end tests (e2e/) and the KEEP=1 demo app.
# Fictional people and a throwaway SQLite DB only: the password below exists nowhere else.
#
#   bin/rails runner "$(cat plugins/approvals/test/e2e_seed.rb)"
#
# Run after db:fixtures:load and the plugin migrations, on Redmine 6.1 and 7.0. Safe to run twice
# (it finds what exists and sets it back to the values below). bin/test runs it
# with SEED=e2e, which sets E2E_SEED=1.
#
# This file ships inside the plugin folder, so it refuses to run anywhere but a throwaway development
# SQLite database started for the tests: it overwrites roles by name, creates users with a known
# password, adds workflows and changes the theme.
unless Rails.env.development? && ActiveRecord::Base.connection.adapter_name.match?(/sqlite/i) && ENV['E2E_SEED'] == '1'
  abort 'e2e_seed.rb refused: it only runs in development on SQLite with E2E_SEED=1 (bin/test SEED=e2e)'
end

module ApprovalsE2eSeed
  PASSWORD = 'demo-pass-123' # test credential, fictional, demo DB only

  module_function

  def run
    ActionMailer::Base.perform_deliveries = false
    statuses = ensure_statuses
    trackers = Tracker.where(name: ['Bug', 'Feature request']).sorted.to_a
    trackers = Tracker.sorted.first(2) if trackers.empty?
    roles = ensure_roles
    ensure_workflows(roles.values, trackers, statuses.values_at(:new, :progress, :deploy, :closed))
    users = ensure_users

    payments = ensure_project('Payments Demo', 'payments-demo', trackers, %w[issue_tracking approvals])
    engineering = ensure_project('Engineering Demo', 'engineering-demo', trackers, %w[issue_tracking approvals])
    tools = ensure_project('Internal Tools', 'internal-tools', trackers, %w[issue_tracking])
    members(payments, users, roles)
    members(engineering, users, roles)
    ensure_member(tools, users[:sara], roles[:requester])

    ApprovalProjectSetting.find_or_initialize_by(project_id: payments.id).update!(
      default_on: false,
      default_approver_ids: [users[:omar].id, users[:lina].id],
      locked_status_ids: [statuses[:deploy].id, statuses[:closed].id],
      approved_status_id: nil,
      approval_mode: 'sequential'
    )
    # same people and locks, but everyone is asked at once
    ApprovalProjectSetting.find_or_initialize_by(project_id: engineering.id).update!(
      default_on: false,
      default_approver_ids: [users[:omar].id, users[:lina].id],
      locked_status_ids: [statuses[:deploy].id, statuses[:closed].id],
      approved_status_id: nil,
      approval_mode: 'parallel'
    )
    legacy_ticket(payments, trackers.first, users, statuses[:new])

    # E2E_THEME: run the tests with a site's own theme (it must be installed in public/themes)
    theme = ENV['E2E_THEME'].to_s
    Setting.ui_theme = theme if theme.present? && Redmine::Themes.theme(theme)
    puts "e2e seed ok: #{User.where(login: users.keys.map(&:to_s)).count} users, projects #{payments.identifier}, #{engineering.identifier}"
  end

  def ensure_statuses
    new = IssueStatus.find_by(name: 'New') || IssueStatus.sorted.first
    closed = IssueStatus.find_by(name: 'Closed') || IssueStatus.where(is_closed: true).sorted.first
    progress = IssueStatus.find_or_create_by!(name: 'In Progress') { |s| s.is_closed = false }
    deploy = IssueStatus.find_or_create_by!(name: 'Deploy') { |s| s.is_closed = false }
    { new: new, progress: progress, deploy: deploy, closed: closed }
  end

  def ensure_roles
    issues = %i[view_issues add_issues edit_issues add_issue_notes]
    {
      requester: role('Requester', issues + %i[request_approvals view_approvals manage_approvals]),
      approver: role('Approver', %i[view_issues edit_issues add_issue_notes view_approvals]),
      developer: role('Developer', %i[view_issues edit_issues add_issue_notes view_approvals])
    }
  end

  def role(name, permissions)
    role = Role.find_or_initialize_by(name: name)
    role.permissions = permissions
    role.issues_visibility = 'all'
    role.assignable = true
    role.save!
    role
  end

  # Every move between the four statuses, in both directions, for each role and tracker.
  def ensure_workflows(roles, trackers, statuses)
    roles.product(trackers, statuses, statuses).each do |role, tracker, from, to|
      next if from == to

      WorkflowTransition.find_or_create_by!(role_id: role.id, tracker_id: tracker.id,
                                            old_status_id: from.id, new_status_id: to.id)
    end
  end

  def ensure_users
    {
      sara: person('sara', 'Sara', 'Khan'),
      omar: person('omar', 'Omar', 'Haddad'),
      lina: person('lina', 'Lina', 'Saleh'),
      karim: person('karim', 'Karim', 'Aziz'),
      nadia: person('nadia', 'Nadia', 'Farah')
    }
  end

  def person(login, first, last)
    user = User.find_by(login: login) || User.new
    user.assign_attributes(login: login, firstname: first, lastname: last, mail: "#{login}@demo.invalid",
                           language: 'en', status: User::STATUS_ACTIVE)
    user.password = user.password_confirmation = PASSWORD
    user.must_change_passwd = false
    user.save!
    user
  end

  def ensure_project(name, identifier, trackers, modules)
    project = Project.find_by(identifier: identifier) || Project.new
    project.name = name
    project.identifier = identifier
    project.is_public = false
    project.description = "Demo project for the approvals end-to-end tests: #{name}"
    project.enabled_module_names = modules
    project.trackers = trackers
    project.save!
    project
  end

  def members(project, users, roles)
    ensure_member(project, users[:sara], roles[:requester])
    ensure_member(project, users[:omar], roles[:approver])
    ensure_member(project, users[:lina], roles[:approver])
    ensure_member(project, users[:nadia], roles[:approver])
    ensure_member(project, users[:karim], roles[:developer])
  end

  def ensure_member(project, user, role)
    member = Member.find_by(project_id: project.id, user_id: user.id)
    if member
      member.role_ids = [role.id]
    else
      Member.create!(project: project, user: user, role_ids: [role.id])
    end
  end

  # Scene 1 of the video: an approval the old way, as plain notes and reassignments.
  def legacy_ticket(project, tracker, users, status)
    subject = 'Payment provider fee update'
    return if Issue.exists?(project_id: project.id, subject: subject)

    issue = Issue.create!(project: project, tracker: tracker, author: users[:sara], status: status,
                          priority: IssuePriority.default || IssuePriority.first, subject: subject,
                          description: 'The provider changes its card fees on the 1st. Please approve the new fee table.')
    steps = [
      [users[:sara], 'Omar, please approve and assign to Lina', users[:omar]],
      [users[:omar], 'approved', users[:lina]],
      [users[:sara], 'Lina please approve', users[:lina]]
    ]
    steps.each_with_index do |(author, note, assignee), i|
      issue.reload
      issue.clear_journal # init_journal reuses the one of the last save
      journal = issue.init_journal(author, note)
      journal.notify = false
      issue.assigned_to = assignee
      issue.save!
      Journal.where(id: journal.id).update_all(created_on: (steps.size - i).days.ago)
    end
  end
end

ApprovalsE2eSeed.run
