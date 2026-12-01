# Changelog

## 0.7.0 (2026-12-01)
- First public release.
- Mattermost address and token file are plugin settings (Administration > Plugins > Approvals). The token stays in a file on the server; it is used only from a plain file of at most 200 bytes that holds a Mattermost token, and a second line in the file pins the server it may be sent to.
- Mattermost addresses may include a path.
- The plugin id is `approvals` (it was `ottu_approvals` in earlier, internal versions).

## 0.6.1 (2026-11-30)
- Tickets without an approval show no empty Approval box; a plain "Ask for approval" link in the top action row opens it.

## 0.6.0 (2026-11-18)
- Remove a person still waiting from a running request (the x on their chip).
- People waited on are told when they are removed or the request is cancelled.

## 0.5.0 (2026-11-16)
- "My approvals (n)" link in the top bar, opening the tickets waiting on you.

## 0.4.1 (2026-11-16)
- Grip on approver chips, so drag-to-reorder is visible.

## 0.4.0 (2026-11-16)
- Drag approvers into order before asking; "Change order" for the people still waiting.

## 0.3.0 (2026-11-13)
- Add an approver to a waiting request; the requester's own approval is written to the history.

## 0.2.0 (2026-11-12)
- Mattermost DMs from a bot account, people found by email; the settings tab offers only possible approvers.

## 0.1.0 (2026-11-12)
- Approval rounds on tickets: ask, approve, reject with a reason, ask again, swap, cancel; one at a time or all at once.
- Status locks until approved, optional status move and assignee on the final approval.
- Email notices, "Waiting for approval from" filter, "Approval" column, My page block.
