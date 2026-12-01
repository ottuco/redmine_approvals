# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The edit form carries the switch as it was drawn. The panel changes the round without
# refreshing that form, so a stale form must not undo or break what the panel did.
class ApprovalSwitchTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  def setup
    super
    enable_approvals(Project.find(1), locked: [5])
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    Issue.find(2).update_column(:project_id, 1)
    log_user('jsmith', 'jsmith')
  end

  def test_the_edit_form_carries_what_it_was_drawn_from
    get '/issues/2'

    assert_select 'form#issue-form input[type=hidden][name=?]', 'issue[approval_seen]'
  end

  def test_asking_in_the_panel_then_saving_the_stale_form_keeps_the_round
    get '/issues/2'
    seen = seen_value
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    assert_equal 'pending', round.state

    put '/issues/2', params: { issue: { notes: 'a comment', approval_requested: '0', approval_seen: seen } }

    assert_redirected_to '/issues/2'
    assert_equal 'pending', round.state
    assert_equal 1, Issue.find(2).approval_rounds.count
    assert_equal 'a comment', Issue.find(2).journals.reorder(:id).last.notes
  end

  def test_the_conflict_overwrite_of_a_stale_form_keeps_the_round
    get '/issues/2'
    seen = seen_value
    lock = css_select('input[name="issue[lock_version]"]').first['value']
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true

    put '/issues/2', params: { conflict_resolution: 'overwrite',
                               issue: { notes: 'a comment', approval_requested: '0', approval_seen: seen, lock_version: lock } }

    assert_equal 'pending', round.state
  end

  def test_cancelling_in_the_panel_then_saving_the_stale_form_is_not_refused
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    get '/issues/2'
    seen = seen_value
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]'
    post '/issues/2/approvals/cancel', xhr: true
    assert_equal 'cancelled', round.state

    put '/issues/2', params: { issue: { notes: 'a comment', approval_requested: '1', approval_approver_ids: [''],
                                        approval_seen: seen } }

    assert_redirected_to '/issues/2'
    assert_equal 'cancelled', round.state
    assert_equal 1, Issue.find(2).approval_rounds.count
    assert_equal 'a comment', Issue.find(2).journals.reorder(:id).last.notes
  end

  def test_a_fresh_form_still_starts_a_round
    get '/issues/2/edit'
    seen = seen_value

    put '/issues/2', params: { issue: { subject: 'Needs approval', approval_requested: '1', approval_approver_ids: %w[3],
                                        approval_seen: seen } }

    assert_redirected_to '/issues/2'
    assert_equal 3, round.waiting_on.id
  end

  def test_a_fresh_form_still_cancels_the_round
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    get '/issues/2/edit'
    seen = seen_value

    put '/issues/2', params: { issue: { subject: 'Not needed', approval_requested: '0', approval_seen: seen } }

    assert_equal 'cancelled', round.state
  end

  def test_a_form_drawn_before_a_rejection_does_not_start_a_new_round
    get '/issues/2'
    seen = seen_value
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    post '/logout'
    log_user('dlopper', 'foo')
    post '/issues/2/approvals/reject', params: { reason: 'No' }, xhr: true
    post '/logout'
    log_user('jsmith', 'jsmith')

    put '/issues/2', params: { issue: { notes: 'x', approval_requested: '1', approval_approver_ids: %w[3], approval_seen: seen } }

    assert_equal 1, Issue.find(2).approval_rounds.count
    assert_equal 'rejected', round.state
  end

  def test_the_panel_redraws_the_switch_for_the_new_state
    get '/issues/2'
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]', 0

    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true

    assert_includes response.body, 'approval-switch'
    assert_includes response.body, 'issue[approval_seen]'
    assert_match(/approval_requested[^>]*checked/, response.body)
  end

  # Redmine re-renders the form through PATCH /issues/:id/edit.js when the status, tracker, project
  # or category changes. That refresh writes a fresh marker, so it must not keep a stale switch.
  def test_the_ajax_refresh_of_a_stale_form_shows_the_round_started_meanwhile
    get '/issues/2'
    seen = seen_value
    assert_equal '0', seen
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    assert_equal 'pending', round.state

    patch '/issues/2/edit.js', params: { issue: { status_id: 3, approval_requested: '0', approval_seen: seen } }, xhr: true

    form = refreshed_form
    assert_equal "#{round.id}-pending", form.at_css('input[name="issue[approval_seen]"]')['value']
    assert form.at_css('input[type=checkbox][name="issue[approval_requested]"][checked]'), 'the switch is not checked'

    patch '/issues/2', params: { issue: { notes: 'after refresh', approval_requested: '1',
                                          approval_seen: form.at_css('input[name="issue[approval_seen]"]')['value'] } }

    assert_redirected_to '/issues/2'
    assert_equal 'pending', round.state
    assert_equal 1, Issue.find(2).approval_rounds.count
  end

  def test_the_ajax_refresh_of_a_stale_form_shows_the_round_cancelled_meanwhile
    post '/issues/2/approvals', params: { approver_ids: %w[3] }, xhr: true
    get '/issues/2'
    seen = seen_value
    assert_select 'input[type=checkbox][name=?][checked]', 'issue[approval_requested]'
    post '/issues/2/approvals/cancel', xhr: true
    assert_equal 'cancelled', round.state

    patch '/issues/2/edit.js', params: { issue: { status_id: 3, approval_requested: '1', approval_seen: seen } }, xhr: true

    form = refreshed_form
    assert form.at_css('input[type=checkbox][name="issue[approval_requested]"]'), 'the switch is missing'
    assert_nil form.at_css('input[type=checkbox][name="issue[approval_requested]"][checked]'), 'the switch is checked'

    patch '/issues/2', params: { issue: { notes: 'after refresh', approval_requested: '0',
                                          approval_seen: form.at_css('input[name="issue[approval_seen]"]')['value'] } }

    assert_redirected_to '/issues/2'
    assert_equal 'cancelled', round.state
    assert_equal 1, Issue.find(2).approval_rounds.count
    assert_equal 'after refresh', Issue.find(2).journals.reorder(:id).last.notes
  end

  def test_the_ajax_refresh_of_a_fresh_form_keeps_what_the_user_ticked
    get '/issues/2'
    seen = seen_value

    patch '/issues/2/edit.js', params: { issue: { status_id: 3, approval_requested: '1', approval_seen: seen } }, xhr: true

    assert refreshed_form.at_css('input[type=checkbox][name="issue[approval_requested]"][checked]'), 'the switch is not checked'
  end

  private

  def round
    Issue.find(2).approval_round
  end

  def seen_value
    css_select('input[name="issue[approval_seen]"]').first['value']
  end

  # The form html inside the edit.js response (a JavaScript string literal).
  def refreshed_form
    js = response.body[/replaceIssueFormWith\('(.*)'\)/m, 1]
    Nokogiri::HTML.fragment(js.gsub('\\"', '"').gsub('\\/', '/').gsub('\\n', "\n").gsub("\\'", "'"))
  end
end
