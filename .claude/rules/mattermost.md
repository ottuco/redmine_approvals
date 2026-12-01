---
paths:
  - "lib/approvals/mattermost.rb"
  - "lib/approvals/notifier.rb"
  - "app/jobs/**"
  - "app/views/settings/**"
---

# Mattermost token

- The bot token is read only from the file named in the plugin settings. Never store it in the database, a setting, a job argument or a log line (errors show `[token]`).
- Keep the token-file checks: plain file, at most 200 bytes, token format, and the optional second line pinning the server (a mismatch turns DMs off).
- The address must be https (plain http only for loopback). A failed delivery is logged and never blocks an approval.
