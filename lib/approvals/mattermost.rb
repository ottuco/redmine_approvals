# frozen_string_literal: true

require 'net/http'
require 'json'
require 'digest'

module Approvals
  # Direct messages from a Mattermost bot account. Each person is found by their Redmine email (the
  # same email must be used in Mattermost). The server address and the path of the token file are
  # plugin settings (Administration > Plugins > Approvals). The bot's access token is a secret: it
  # lives in that file on the server (not in the database or the repo), is read when a DM is sent,
  # and is never logged. Swapping the bot means replacing the file; nothing restarts.
  module Mattermost
    # A Mattermost access token: 26 lowercase letters and digits. A file that holds anything else is
    # not sent anywhere, so the settings page cannot be used to mail a server file to another host.
    TOKEN = /\A[a-z0-9]{26}\z/
    TOKEN_FILE_MAX = 200

    # A non-2xx answer. step names the API call ("user", "me", "direct", "post").
    class HttpError < StandardError
      attr_accessor :step

      def code = message
    end

    class << self
      # Tests point this at a fake: a callable (verb, path, body, token) returning the parsed JSON
      # answer and raising HttpError on a non-2xx; nil restores Net::HTTP.
      attr_writer :transport

      def transport
        @transport || method(:request)
      end

      # The server address, or '' when it is not set or not https (plain http only for this machine).
      def url
        value = setting('mattermost_url').chomp('/')
        uri = URI.parse(value)
        return value if uri.is_a?(URI::HTTPS) && uri.host.present?
        return value if uri.is_a?(URI::HTTP) && %w[127.0.0.1 localhost ::1].include?(uri.host)

        ''
      rescue URI::InvalidURIError
        ''
      end

      def token_file
        setting('mattermost_token_file')
      end

      # The bot token, or '' when the address or the file is not set, the file is not a plain readable
      # file, or it does not hold a token (DMs are then off; email still goes out). The file holds the
      # token, and optionally the server address on a second line: then the token is only ever sent
      # there, whatever the settings page says.
      def token
        path = token_file
        return '' if url.empty? || path.empty? || !File.file?(path)

        content = File.open(path, 'rb') { |f| f.read(TOKEN_FILE_MAX + 1) }.to_s
        return not_a_token if content.bytesize > TOKEN_FILE_MAX

        lines = content.lines.map(&:strip).reject(&:empty?)
        return '' if lines.empty?
        return not_a_token unless lines.size <= 2 && lines.first.match?(TOKEN)
        if lines[1].nil?
          # once a day per token (the cache is shared by the Puma workers)
          if Rails.cache.write("approvals/mm_unpinned/#{Digest::SHA256.hexdigest(lines.first)[0, 16]}", true,
                               expires_in: 1.day, unless_exist: true)
            log 'token file has no server line: the token goes to whatever address the settings say'
          end
        elsif lines[1].chomp('/') != url
          log 'token file is for another server than the address setting'
          return ''
        end

        lines.first
      rescue SystemCallError
        ''
      end

      def enabled?
        !token.empty?
      end

      # Queues one DM. Nothing is queued while there is no token. Never raises.
      def deliver(user, text)
        return unless enabled?

        ApprovalsMattermostJob.perform_later(user.id, text)
      rescue StandardError => e
        log "not queued (#{e.class})"
      end

      # Runs in the job: finds the person, opens the bot's DM channel with them and posts. A failure
      # is logged without the token or the email, and never raised.
      def post_dm(user_id, text)
        secret = token
        return if secret.empty?

        target = mattermost_id(User.find_by(id: user_id), secret)
        return log("no mattermost user for user #{user_id}") unless target

        channel = begin
          call(:post, '/api/v4/channels/direct', [bot_id(secret), target], secret, 'direct')['id']
        rescue HttpError
          Rails.cache.delete(user_key(User.find_by(id: user_id))) # the cached account may be gone: look it up again next time
          raise
        end
        call(:post, '/api/v4/posts', { channel_id: channel, message: text }, secret, 'post')
      rescue HttpError => e
        log "#{e.step} http #{e.code}"
      rescue StandardError => e
        message = e.message.to_s
        message = message.gsub(secret, '[token]') if secret.present?
        log "delivery failed (#{e.class}: #{message})"
      end

      private

      # The Mattermost user with the same email; nil when there is none (404). Cached for a day.
      def mattermost_id(user, secret)
        email = user&.mail.to_s.strip.downcase
        return nil if email.empty?

        Rails.cache.fetch(user_key(user), expires_in: 1.day, skip_nil: true) do
          call(:get, "/api/v4/users/email/#{ERB::Util.url_encode(email)}", nil, secret, 'user')['id']
        rescue HttpError => e
          raise unless e.code == '404'
        end
      end

      # Cache key for a person's Mattermost id: a hash, so no email ends up in a key or file name.
      def user_key(user)
        "approvals/mm_user/#{Digest::SHA256.hexdigest(user&.mail.to_s.strip.downcase)[0, 32]}"
      end

      # The bot's own user id. Cached per token, so a new bot is picked up as soon as the file changes.
      def bot_id(secret)
        key = "approvals/mm_bot/#{Digest::SHA256.hexdigest(secret)[0, 16]}"
        Rails.cache.fetch(key, expires_in: 1.day) { call(:get, '/api/v4/users/me', nil, secret, 'me')['id'] }
      end

      def call(verb, path, body, secret, step)
        transport.call(verb, path, body, secret)
      rescue HttpError => e
        e.step = step
        raise
      end

      def setting(name)
        (Setting.plugin_approvals || {})[name].to_s.strip
      end

      def not_a_token
        log 'token file is not a token'
        ''
      end

      def log(message)
        Rails.logger.warn "approvals: mattermost #{message}"
      end

      def request(verb, path, body, secret)
        uri = URI.parse(url + path) # keeps a path in the address (https://host/mattermost)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = http.read_timeout = http.write_timeout = 5
        req = (verb == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
        req['Authorization'] = "Bearer #{secret}"
        if body
          req['Content-Type'] = 'application/json'
          req.body = body.to_json
        end
        res = http.request(req)
        raise HttpError, res.code unless res.is_a?(Net::HTTPSuccess)

        res.body.to_s.empty? ? {} : JSON.parse(res.body)
      end
    end
  end
end
