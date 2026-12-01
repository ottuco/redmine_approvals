# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class ApprovalNotifyTest < Redmine::IntegrationTest
  fixtures :projects, :users, :email_addresses, :members, :member_roles, :roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :issues, :enumerations, :workflows,
           :issue_categories, :versions, :journals, :journal_details, :custom_fields, :custom_values,
           :custom_fields_projects, :custom_fields_trackers, :issue_relations, :queries, :attachments

  # jsmith (2) is the requester; dlopper (3), rhill (4) approve. Nothing is sent yet.
  def setup
    super
    enable_approvals(Project.find(1), locked: [5])
    [1, 2].each { |id| Role.find(id).add_permission!(:view_approvals) }
    Role.find(1).add_permission!(:request_approvals)
    [1, 4].each { |id| Member.create!(project_id: 1, user_id: id, role_ids: [2]) }
    @posts = fake_mattermost
    ActionMailer::Base.deliveries.clear
  end

  def teardown
    ApprovalsMattermostJob.queue_adapter = ActiveJob::Base.queue_adapter
    unfake_mattermost
    super
  end

  def test_request_notifies_only_waiting_on
    as('jsmith') { ask }

    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
    assert_match %r{Approval needed: Cannot print recipes}, @posts.first.last
    assert_match %r{/issues/1}, @posts.first.last
  end

  def test_mail_subject_and_link
    as('jsmith') { ask }

    mail = approval_mails.first
    assert_equal '[eCookbook - Bug #1] Approval needed: Cannot print recipes', mail.subject
    assert_includes mail.text_part.body.to_s, '/issues/1'
    assert_includes mail.html_part.body.to_s, '/issues/1'
  end

  def test_step_approval_notifies_next_and_nothing_else
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('dlopper') { act(:approve) }

    assert_equal [%w[rhill@somenet.foo]], ActionMailer::Base.deliveries.map(&:to)
    assert_equal ['rhill@somenet.foo'], @posts.map(&:first)
    assert_empty redmine_mails, 'the approval step must not send an "issue updated" mail'
  end

  def test_final_approval_notifies_requester_and_assignee
    Issue.find(1).update_column(:assigned_to_id, 3)
    as('jsmith') { ask }
    as('dlopper') { act(:approve) }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('rhill') { act(:approve) }

    assert_equal %w[dlopper@somenet.foo jsmith@somenet.foo], approval_mails.flat_map(&:to).sort
    assert(approval_mails.all? { |m| m.subject.start_with?('[eCookbook - Bug #1] Approved:') })
    assert_equal ['dlopper@somenet.foo', 'jsmith@somenet.foo'], @posts.map(&:first).sort
  end

  # R19: outcomes also get Redmine's normal "issue updated" mail (watchers, assignee).
  def test_final_approval_also_sends_the_normal_issue_mail
    Issue.find(1).add_watcher(User.find(4))
    as('jsmith') { ask(%w[2 3]) }
    ActionMailer::Base.deliveries.clear

    as('dlopper') { act(:approve) }

    assert_includes redmine_mails.flat_map(&:to), 'rhill@somenet.foo'
  end

  def test_final_approval_with_status_change_keeps_the_normal_issue_mail
    enable_approvals(Project.find(1), locked: [5], approved_status: 2)
    as('jsmith') { ask(%w[2 4]) }
    ActionMailer::Base.deliveries.clear

    as('rhill') { act(:approve) }

    assert_equal 2, Issue.find(1).status_id
    assert_equal 1, approval_mails.size
    assert_equal ['jsmith@somenet.foo'], approval_mails.first.to
    assert_not_empty redmine_mails
  end

  def test_reject_notifies_requester
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('dlopper') { act(:reject, reason: 'No rollback plan') }

    assert_equal [%w[jsmith@somenet.foo]], approval_mails.map(&:to)
    mail = approval_mails.first
    assert mail.subject.start_with?('[eCookbook - Bug #1] Rejected:'), mail.subject
    assert_includes mail.text_part.body.to_s, 'No rollback plan'
    assert_equal ['jsmith@somenet.foo'], @posts.map(&:first)
  end

  # R19: a rejection also reaches watchers through Redmine's normal "issue updated" mail.
  def test_reject_also_sends_the_normal_issue_mail_to_watchers
    Issue.find(1).add_watcher(User.find(4))
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear

    as('dlopper') { act(:reject, reason: 'No rollback plan') }

    assert_includes redmine_mails.flat_map(&:to), 'rhill@somenet.foo'
  end

  def test_swap_notifies_the_new_approver
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:swap, old_id: 3, new_id: 1) }

    assert_equal [%w[admin@somenet.foo]], ActionMailer::Base.deliveries.map(&:to)
    assert_equal ['admin@somenet.foo'], @posts.map(&:first)
  end

  # One at a time: only dlopper was asked, so only he is told; rhill (queued) never heard of it.
  def test_cancel_tells_the_people_already_asked_and_sends_the_normal_issue_mail
    Issue.find(1).add_watcher(User.find(4))
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:cancel) }

    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
    assert_equal '[eCookbook - Bug #1] Approval cancelled: Cannot print recipes', approval_mails.first.subject
    assert_equal ['dlopper@somenet.foo'], @posts.map(&:first)
    assert_match %r{Approval cancelled: Cannot print recipes}, @posts.first.last
    assert_includes redmine_mails.flat_map(&:to), 'rhill@somenet.foo'
  end

  def test_removing_the_one_waited_on_tells_them_and_the_next
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:remove, person_id: 3) }

    subjects = approval_mails.to_h { |m| [m.to.first, m.subject] }
    assert_equal({ 'dlopper@somenet.foo' => '[eCookbook - Bug #1] No longer needs your approval: Cannot print recipes',
                   'rhill@somenet.foo' => '[eCookbook - Bug #1] Approval needed: Cannot print recipes' }, subjects)
    assert_equal %w[dlopper@somenet.foo rhill@somenet.foo], @posts.map(&:first).sort
    assert_empty redmine_mails, 'a removal must not send an "issue updated" mail'
  end

  def test_removing_someone_not_asked_yet_tells_nobody
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('jsmith') { act(:remove, person_id: 4) }

    assert_response :success
    assert_empty ActionMailer::Base.deliveries
    assert_empty @posts
  end

  def test_next_approver_who_is_new_is_the_one_notified
    as('jsmith') { ask }
    ActionMailer::Base.deliveries.clear
    @posts.clear

    as('dlopper') { act(:approve, next_id: 1) }

    assert_equal [%w[admin@somenet.foo]], approval_mails.map(&:to)
    assert_equal ['admin@somenet.foo'], @posts.map(&:first)
  end

  def test_new_ticket_with_switch_sends_added_mail_and_our_mail_but_no_updated_mail
    as('jsmith') do
      post '/projects/ecookbook/issues', params: {
        issue: { subject: 'Needs eyes', tracker_id: 1, priority_id: 5, assigned_to_id: 4,
                 approval_requested: '1', approval_approver_ids: %w[2 3] }
      }
    end

    assert_not_empty ActionMailer::Base.deliveries.select { |m| m.message_id =~ /redmine\.issue-/ }
    assert_empty redmine_mails.reject { |m| m.message_id =~ /redmine\.issue-/ }
    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
  end

  # The DM goes to the Mattermost user with the same email, from the bot, with the bot's token.
  def test_dm_is_sent_by_the_bot_to_the_user_with_the_same_email
    as('jsmith') { ask }

    assert_equal [[:get, '/api/v4/users/email/dlopper%40somenet.foo'], [:get, '/api/v4/users/me'],
                  [:post, '/api/v4/channels/direct'], [:post, '/api/v4/posts']],
                 @mm_calls.map { |verb, path, _| [verb, path] }
    assert_equal [MM_TOKEN], @mm_calls.map(&:last).uniq
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
  end

  def test_someone_without_a_mattermost_account_gets_no_dm_and_it_is_logged
    fake = Approvals::Mattermost.transport
    Approvals::Mattermost.transport = lambda do |verb, path, body, token|
      raise Approvals::Mattermost::HttpError, '404' if path.include?('dlopper')

      fake.call(verb, path, body, token)
    end

    out = capture_log { as('jsmith') { ask } }

    assert_empty @posts
    assert_includes out, 'approvals: mattermost no mattermost user for user 3'
    assert_not_includes out, 'dlopper@somenet.foo'
    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
  end

  def test_mattermost_failure_does_not_block
    Approvals::Mattermost.transport = ->(*) { raise 'boom' }
    as('jsmith') { ask }

    as('dlopper') { act(:approve) }

    assert_response :success
    assert_equal [2, 3], Issue.find(1).approval_round.progress
    assert_equal 4, Issue.find(1).approval_round.waiting_on.id
    assert_not_empty approval_mails
  end

  def test_mail_failure_does_not_block
    ActionMailer::Base.add_delivery_method :down, Class.new { def initialize(_) = nil; def deliver!(_) = raise('smtp down') }
    was = [ActionMailer::Base.delivery_method, ActionMailer::Base.raise_delivery_errors]
    ActionMailer::Base.delivery_method = :down
    ActionMailer::Base.raise_delivery_errors = true
    begin
      as('jsmith') { ask }
    ensure
      ActionMailer::Base.delivery_method, ActionMailer::Base.raise_delivery_errors = was
    end

    assert_response :success
    assert_equal 'pending', Issue.find(1).approval_round.state
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
  end

  def test_no_token_file_no_dm
    mattermost_settings(token_file: '/nonexistent/mattermost-bot-token')

    as('jsmith') { ask }

    assert_empty @mm_calls
    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
  end

  def test_an_empty_token_file_means_no_dm
    File.write(@mm_token_file.path, "  \n")

    as('jsmith') { ask }

    assert_empty @mm_calls
  end

  # The Mattermost address and the token file come from the plugin settings page (admins only).
  def test_admin_sets_mattermost_on_the_plugin_settings_page
    mattermost_settings(url: '', token_file: '')
    log_user('admin', 'admin')
    get '/settings/plugin/approvals'
    assert_response :success
    assert_select 'input[name=?]', 'settings[mattermost_url]'
    assert_select 'input[name=?]', 'settings[mattermost_token_file]'

    post '/settings/plugin/approvals',
         params: { settings: { mattermost_url: MM_URL, mattermost_token_file: @mm_token_file.path } }

    assert_equal({ 'mattermost_url' => MM_URL, 'mattermost_token_file' => @mm_token_file.path },
                 Setting.plugin_approvals.to_h.slice('mattermost_url', 'mattermost_token_file'))
    as('jsmith') { ask }
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
  end

  def test_only_admins_see_the_plugin_settings
    log_user('jsmith', 'jsmith')
    get '/settings/plugin/approvals'
    assert_response :forbidden
  end

  def test_no_address_no_dm_but_mail
    mattermost_settings(url: '')

    as('jsmith') { ask }

    assert_empty @mm_calls
    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to)
  end

  def test_a_plain_http_address_elsewhere_is_refused
    mattermost_settings(url: 'http://mattermost.test')

    as('jsmith') { ask }

    assert_empty @mm_calls
  end

  # Pointing the token file at another server file must not send that file's content anywhere.
  def test_a_file_that_is_not_a_token_is_never_sent
    File.write(@mm_token_file.path, "production:\n  password: hunter2\n")

    out = capture_log { as('jsmith') { ask } }

    assert_empty @mm_calls
    assert_includes out, 'approvals: mattermost token file is not a token'
    assert_not_includes out, 'hunter2'
    assert_equal [%w[dlopper@somenet.foo]], approval_mails.map(&:to), 'email still goes out'
  end

  # A token followed by padding that strip would remove: only the size limit refuses it.
  def test_a_big_file_is_never_read_as_a_token
    File.write(@mm_token_file.path, "#{MM_TOKEN}#{' ' * 200}\n")

    as('jsmith') { ask }

    assert_empty @mm_calls
  end

  # Devices, pipes and folders are not read (a device such as /dev/zero would never end).
  def test_a_token_file_that_is_not_a_plain_file_is_ignored
    ['/dev/zero', Dir.tmpdir].each do |path|
      mattermost_settings(token_file: path)

      as('jsmith') { ask }
      as('jsmith') { act(:cancel) }
    end

    assert_empty @mm_calls
    assert_equal 2, approval_mails.count { |m| m.subject.include?('Approval needed') }, 'email still goes out'
  end

  # A second line in the token file pins the server: the token is never sent anywhere else, even
  # when an admin changes the address on the settings page.
  def test_a_pinned_server_is_used_and_another_address_is_refused
    File.write(@mm_token_file.path, "#{MM_TOKEN}\n#{MM_URL}/\n")
    as('jsmith') { ask }
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
    as('jsmith') { act(:cancel) }
    @mm_calls.clear

    mattermost_settings(url: 'https://elsewhere.test')
    out = capture_log { as('jsmith') { ask } }

    assert_empty @mm_calls
    assert_includes out, 'approvals: mattermost token file is for another server than the address setting'
  end

  def test_an_unpinned_token_file_is_logged_and_still_used
    out = capture_log { as('jsmith') { ask } }

    assert_includes out, 'approvals: mattermost token file has no server line'
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
  end

  def test_a_pinned_token_file_logs_no_warning
    File.write(@mm_token_file.path, "#{MM_TOKEN}\n#{MM_URL}\n")

    out = capture_log { as('jsmith') { ask } }

    assert_not_includes out, 'no server line'
  end

  # Mattermost can live under a path (https://host/mattermost); the API calls keep it.
  def test_an_address_with_a_path_keeps_the_path
    with_fake_mattermost_server(200) do |url, requests|
      mattermost_settings(url: "#{url}/mattermost/")
      Approvals::Mattermost.transport = nil

      as('jsmith') { ask }

      assert_equal 'GET /mattermost/api/v4/users/email/dlopper%40somenet.foo', requests.first[:line]
      assert_equal 4, requests.size
    end
  end

  # The DM is queued with the user id and the text, and sent by the job, not inside the request.
  def test_mattermost_is_queued_not_sent_in_the_request
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    ApprovalsMattermostJob.queue_adapter = adapter

    as('jsmith') { ask }

    assert_empty @mm_calls, 'nothing is sent while the request runs'
    jobs = adapter.enqueued_jobs.select { |j| j[:job] == ApprovalsMattermostJob }
    assert_equal 1, jobs.size
    assert_equal 3, jobs.first[:args].first
    assert_kind_of String, jobs.first[:args].last
    assert_not_includes jobs.first[:args].join, MM_TOKEN, 'the token is not a job argument'

    ApprovalsMattermostJob.perform_now(*jobs.first[:args])

    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first)
  end

  # ActiveJob's "Enqueued ... with arguments" line would put the DM text (ticket subject, link) into
  # production.log.
  def test_job_arguments_are_not_logged
    out = StringIO.new
    old = ActiveJob::Base.logger
    ActiveJob::Base.logger = ActiveSupport::Logger.new(out)
    begin
      as('jsmith') { ask }
    ensure
      ActiveJob::Base.logger = old
    end

    lines = out.string.lines.select { |l| l.include?('ApprovalsMattermostJob') }
    assert_operator lines.size, :>=, 2, 'the job lifecycle is still logged'
    assert_empty lines.select { |l| l.include?('with arguments') }
    assert_not_includes out.string, 'Cannot print recipes'
    assert_equal %w[dlopper@somenet.foo], @posts.map(&:first), 'the DM itself was still sent'
  end

  def test_no_job_is_queued_without_a_token
    mattermost_settings(token_file: '/nonexistent/mattermost-bot-token')
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    ApprovalsMattermostJob.queue_adapter = adapter

    as('jsmith') { ask }

    assert_empty adapter.enqueued_jobs.select { |j| j[:job] == ApprovalsMattermostJob }
  end

  def test_token_is_never_logged
    Approvals::Mattermost.transport = ->(*) { raise "boom #{MM_TOKEN}" }

    out = capture_log { as('jsmith') { ask } }

    assert_includes out, 'approvals: mattermost delivery failed (RuntimeError: boom [token])'
    assert_not_includes out, MM_TOKEN
  end

  # Through real HTTP to a local stand-in for Mattermost: the token goes in the Authorization header
  # and the DM is posted to the channel the bot opened.
  def test_real_http_sends_the_bearer_token_and_posts_the_dm
    with_fake_mattermost_server(200) do |url, requests|
      mattermost_settings(url: url)
      Approvals::Mattermost.transport = nil

      as('jsmith') { ask }

      assert_equal ['GET /api/v4/users/email/dlopper%40somenet.foo', 'GET /api/v4/users/me',
                    'POST /api/v4/channels/direct', 'POST /api/v4/posts'], requests.map { |r| r[:line] }
      assert_equal ["Bearer #{MM_TOKEN}"], requests.map { |r| r[:auth] }.uniq
      assert_equal %w[bot mm-dlopper], JSON.parse(requests[2][:body])
      assert_equal 'dm-1', JSON.parse(requests[3][:body])['channel_id']
      assert_match %r{Approval needed: Cannot print recipes}, JSON.parse(requests[3][:body])['message']
    end
  end

  def test_a_bad_status_is_logged_without_the_token
    with_fake_mattermost_server(403) do |url, _requests|
      mattermost_settings(url: url)
      Approvals::Mattermost.transport = nil

      out = capture_log { as('jsmith') { ask } }

      assert_includes out, 'approvals: mattermost user http 403'
      assert_not_includes out, MM_TOKEN
    end
  end

  # Production caches the person's and the bot's Mattermost ids (the test env has no cache).
  def test_ids_are_cached_but_not_misses_and_a_new_token_finds_the_new_bot
    with_memory_cache do
      as('jsmith') { ask(%w[2 3]) }
      as('dlopper') { act(:reject, reason: 'No') }       # DM to jsmith
      as('jsmith') { act(:ask_again, approver_ids: %w[2 3]) } # DM to dlopper again
      lookups = @mm_calls.map { |_, path, _| path }

      assert_equal 1, lookups.count('/api/v4/users/email/dlopper%40somenet.foo'), 'found once, then cached'
      assert_equal 1, lookups.count('/api/v4/users/me')
      assert(Rails.cache.instance_variable_get(:@data).keys.none? { |k| k.include?('@') }, 'no email in a cache key')

      File.write(@mm_token_file.path, 'anotherbottoken0123456789a')
      @mm_calls.clear
      as('dlopper') { act(:reject, reason: 'Still no') }

      assert_includes @mm_calls.map { |_, path, _| path }, '/api/v4/users/me', 'a new token asks who the bot is'
    end
  end

  def test_a_missing_account_is_not_cached
    with_memory_cache do
      fake = Approvals::Mattermost.transport
      Approvals::Mattermost.transport = lambda do |verb, path, body, token|
        raise Approvals::Mattermost::HttpError, '404' if path.include?('dlopper')

        fake.call(verb, path, body, token)
      end
      as('jsmith') { ask(%w[2 3]) }
      Approvals::Mattermost.transport = fake

      as('jsmith') { act(:cancel) }
      as('jsmith') { ask(%w[2 3]) }

      assert_equal %w[dlopper@somenet.foo] * 2, @posts.map(&:first),
                   'looked up again, and found this time: the cancel notice, then the new request'
    end
  end

  def test_a_failed_direct_channel_forgets_the_cached_account
    with_memory_cache do
      as('jsmith') { ask(%w[2 3]) }
      fake = Approvals::Mattermost.transport
      Approvals::Mattermost.transport = lambda do |verb, path, body, token|
        raise Approvals::Mattermost::HttpError, '400' if path.end_with?('/channels/direct')

        fake.call(verb, path, body, token)
      end
      as('jsmith') { act(:cancel) }
      as('jsmith') { ask(%w[2 3]) }
      Approvals::Mattermost.transport = fake
      @mm_calls.clear

      as('jsmith') { act(:cancel) }
      as('jsmith') { ask(%w[2 3]) }

      assert_includes @mm_calls.map { |_, path, _| path }, '/api/v4/users/email/dlopper%40somenet.foo'
    end
  end

  private

  def capture_log
    out = StringIO.new
    old = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(out)
    yield
    out.string
  ensure
    Rails.logger = old
  end

  # A local stand-in for Mattermost: answers every request with the given status (and, on 200, the
  # JSON Mattermost would return); yields its base URL and the requests it got.
  def with_fake_mattermost_server(code)
    server = TCPServer.new('127.0.0.1', 0)
    requests = []
    thread = Thread.new do
      loop do
        client = server.accept
        line = client.gets.to_s.split[0, 2].join(' ')
        headers = {}
        while (h = client.gets) && h != "\r\n"
          k, v = h.split(':', 2)
          headers[k.downcase] = v.to_s.strip
        end
        body = client.read(headers['content-length'].to_i)
        requests << { line: line, auth: headers['authorization'], body: body }
        answer = case line
                 when %r{users/email} then { id: 'mm-dlopper' }
                 when %r{users/me} then { id: 'bot' }
                 when %r{channels/direct} then { id: 'dm-1' }
                 else { id: 'post-1' }
                 end.to_json
        answer = '' unless code == 200
        client.write "HTTP/1.1 #{code} X\r\nContent-Type: application/json\r\nContent-Length: #{answer.bytesize}\r\nConnection: close\r\n\r\n#{answer}"
        client.close
      end
    rescue IOError
      nil
    end
    yield "http://127.0.0.1:#{server.addr[1]}", requests
  ensure
    server&.close
    thread&.join(1)
  end

  def with_memory_cache
    was = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    yield
  ensure
    Rails.cache = was
  end

  def ask(ids = %w[2 3 4])
    post '/issues/1/approvals', params: { approver_ids: ids }, xhr: true
  end

  def as(login)
    post '/logout'
    log_user(login, login == 'dlopper' || login == 'rhill' ? 'foo' : login)
    yield
  end

  def act(name, params = {})
    post "/issues/1/approvals/#{name}", params: params, xhr: true
  end

  # Mails Redmine itself sends for ticket changes (they carry a journal or issue message id).
  def redmine_mails
    ActionMailer::Base.deliveries.select { |m| m.message_id =~ /redmine\.(journal|issue)-/ }
  end

  def approval_mails
    ActionMailer::Base.deliveries - redmine_mails
  end
end
