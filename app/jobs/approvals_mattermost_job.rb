# frozen_string_literal: true

# One Mattermost DM, sent outside the request so a slow or dead Mattermost cannot hold a Puma
# thread. Takes the Redmine user id and the text; the bot token is read from its file when it runs.
class ApprovalsMattermostJob < ApplicationJob
  queue_as :default

  # ActiveJob would write the arguments (the DM text with the ticket subject and link) into the log
  # on enqueue and perform.
  self.log_arguments = false

  def perform(user_id, text)
    Approvals::Mattermost.post_dm(user_id, text)
  end
end
