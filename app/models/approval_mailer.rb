# frozen_string_literal: true

# One mail for every approval event, sent to the person who has to act or be told.
class ApprovalMailer < Mailer
  def self.deliver_notice(user, round, event, actor)
    notice(user, round, event.to_s, actor).deliver_later
  end

  def notice(user, round, event, actor)
    issue = round.issue
    redmine_headers 'Project' => issue.project.identifier, 'Issue-Id' => issue.id
    references issue
    @author = actor
    @issue = issue
    @round = round
    @user = user
    @headline = Approvals::Notifier.headline(event.to_sym, issue)
    @reason = round.approvers.detect { |a| a.state == 'rejected' }&.reason if event == 'rejected'
    @issue_url = url_for(controller: 'issues', action: 'show', id: issue)
    mail to: user, subject: "[#{Approvals::Notifier.subject_of(issue)}] #{@headline}"
  end
end
