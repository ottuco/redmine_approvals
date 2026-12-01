# frozen_string_literal: true

require File.expand_path('../../../test/test_helper', __dir__)

module ApprovalsTestHelper
  # Turns the approvals module on for a project and stores its approval
  # settings: locked/approved statuses by IssueStatus id, approvers by User id, mode
  # ('sequential' one at a time, 'parallel' all at once).
  def enable_approvals(project, locked: [], default_on: false, approvers: [], approved_status: nil, mode: nil)
    project.enable_module!('approvals')
    setting = ApprovalProjectSetting.find_or_initialize_by(project_id: project.id)
    setting.update!(
      default_on: default_on,
      default_approver_ids: approvers,
      locked_status_ids: locked,
      approved_status_id: approved_status
    )
    setting.update!(approval_mode: mode) if mode
    project
  end

  MM_TOKEN = 'testbottoken0123456789abcd'
  MM_URL = 'https://mattermost.test'

  # Sets the plugin's Mattermost settings, as an admin would on the plugin settings page.
  def mattermost_settings(url: MM_URL, token_file: @mm_token_file&.path)
    Setting.plugin_approvals = { 'mattermost_url' => url.to_s, 'mattermost_token_file' => token_file.to_s }
  end

  # Fakes the Mattermost API (the only external boundary): a token file, and a transport that answers
  # like Mattermost. Users are found by email ("mm-<email>"), the bot is "bot", a DM channel is
  # "dm-<user>". Returns the posted DMs as [email, message], newest last. Undo with unfake_mattermost.
  def fake_mattermost
    @mm_token_file = Tempfile.new('mm-token')
    @mm_token_file.write("#{MM_TOKEN}\n")
    @mm_token_file.flush
    mattermost_settings
    @mm_calls = []
    dms = []
    Approvals::Mattermost.transport = lambda do |verb, path, body, token|
      @mm_calls << [verb, path, token]
      case path
      when %r{\A/api/v4/users/email/(.+)\z} then { 'id' => "mm-#{CGI.unescape(Regexp.last_match(1))}" }
      when '/api/v4/users/me' then { 'id' => 'bot' }
      when '/api/v4/channels/direct' then { 'id' => "dm-#{body.last}" }
      when '/api/v4/posts'
        dms << [body[:channel_id].delete_prefix('dm-mm-'), body[:message]]
        { 'id' => 'post' }
      else raise "unexpected #{verb} #{path}"
      end
    end
    dms
  end

  def unfake_mattermost
    Approvals::Mattermost.transport = nil
    mattermost_settings(url: '', token_file: '')
    @mm_token_file&.close!
  end
end

class ActiveSupport::TestCase
  include ApprovalsTestHelper
end
