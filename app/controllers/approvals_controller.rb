# frozen_string_literal: true

class ApprovalsController < ApplicationController
  helper :issues, :journals, :custom_fields, :attachments

  before_action :find_approval_issue, :authorize

  def create
    act { |flow| flow.start(params[:approver_ids]) }
  end

  def approve
    act { |flow| flow.approve(next_id: params[:next_id], assign_to_id: params[:assign_to_id], note: text(:note)) }
  end

  def reject
    act { |flow| flow.reject(text(:reason)) }
  end

  def ask_again
    act { |flow| flow.ask_again(params[:approver_ids]) }
  end

  def swap
    act { |flow| flow.swap(params[:old_id], params[:new_id]) }
  end

  def add
    act { |flow| flow.add(params[:person_id]) }
  end

  def remove
    act { |flow| flow.remove(params[:person_id]) }
  end

  def reorder
    act { |flow| flow.reorder(params[:order]) }
  end

  def cancel
    act(&:cancel)
  end

  private

  # Runs one Flow action; a refusal is shown inside the panel (422), never raised.
  def act
    status = :ok
    begin
      yield Approvals::Flow.new(@issue, User.current)
    rescue Approvals::Flow::Denied => e
      @error = e.message
      status = :unprocessable_entity
    rescue ActiveRecord::StaleObjectError
      # The ticket was saved by someone else twice while this ran (Flow#journal! retries once);
      # the whole action was rolled back, so asking again is safe.
      @error = l(:error_approvals_stale)
      status = :conflict
    end
    render_update(status)
  end

  # Free text only: arrays and hashes sent in its place count as empty.
  def text(key)
    params[key].is_a?(String) ? params[key] : nil
  end

  def find_approval_issue
    @issue = Issue.find(params[:issue_id])
    raise Unauthorized unless @issue.visible?

    @project = @issue.project
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  # Answers with JS that redraws the panel and the history, whatever the action did.
  def render_update(status)
    @issue.reload
    @journals = @issue.visible_journals_with_index
    @journals.reverse! if User.current.wants_comments_in_reverse_order?
    @has_changesets = @issue.changesets.visible.exists?
    respond_to { |format| format.js { render :update, status: status } }
  end
end
