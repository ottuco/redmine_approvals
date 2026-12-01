# frozen_string_literal: true

module Approvals
  # Tells people about approval events by mail and Mattermost DM. Never raises: a failed
  # notification must not undo or block the approval itself. The actor is never told.
  module Notifier
    HEADLINES = {
      requested: :mail_approvals_needed, approved_step: :mail_approvals_needed, swapped: :mail_approvals_needed,
      added: :mail_approvals_needed, reordered: :mail_approvals_needed,
      approved: :mail_approvals_approved, rejected: :mail_approvals_rejected,
      removed: :mail_approvals_removed, cancelled: :mail_approvals_cancelled
    }.freeze

    # to: is the person a :swapped, :added or :removed event is about.
    def self.notify(event, round, actor, to: nil)
      issue = Issue.find_by(id: round.issue_id) # what is saved now, after the commit
      return unless issue

      people(event, round, issue, to).uniq.each do |user|
        next if user.id == actor.id || !user.active? || user.mail.blank?

        send_mail(user, round, event, actor)
        Mattermost.deliver(user, "[#{subject_of(issue)}](#{url_of(issue)}) #{headline(event, issue)}")
      end
    rescue StandardError => e
      Rails.logger.warn "approvals: notify #{event} failed for round #{round&.id}: #{e.class}: #{e.message}"
    end

    def self.headline(event, issue)
      I18n.t(HEADLINES.fetch(event), subject: issue.subject)
    end

    def self.subject_of(issue)
      "#{issue.project.name} - #{issue.tracker.name} ##{issue.id}"
    end

    def self.url_of(issue)
      Rails.application.routes.url_helpers.issue_url(issue, Mailer.default_url_options)
    end

    # One at a time: whoever is waited on is told when it is their turn. All at once: everyone
    # pending is told when the round starts, so a step approval has nobody new to tell.
    def self.people(event, round, issue, to)
      list = case event
             when :requested then round.waiting_on_users
             when :approved_step then round.parallel? ? [] : [round.waiting_on]
             when :reordered then [round.waiting_on]
             when :swapped, :added, :removed then [to]
             when :cancelled then round.waiting_on_users # their rows stay pending in a cancelled round
             when :approved then [round.requester, issue.assigned_to]
             when :rejected then [round.requester]
             else []
             end
      list.select { |p| p.is_a?(User) }
    end

    def self.send_mail(user, round, event, actor)
      ApprovalMailer.deliver_notice(user, round, event, actor)
    rescue StandardError => e
      Rails.logger.warn "approvals: mail to user #{user.id} failed: #{e.class}: #{e.message}"
    end
    private_class_method :people, :send_mail
  end
end
