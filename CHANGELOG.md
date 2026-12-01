# Changelog

## 1.0.0 (2026-12-01)

First public release. Used in production at Ottu before release.

- Approval rounds on tickets: ask one or more people, approve in one click, reject with a reason, ask again. One at a time (in list order) or all at once, per project.
- The approver list can be edited while a round runs: swap, add, remove, reorder (drag and drop).
- Status locks: a ticket cannot move into a locked status until its approval is complete (covers forms, bulk edit, context menu and the REST API). Optional status move and assignee on the final approval.
- Every action is written to the ticket history.
- Notices by email and, optionally, Mattermost direct message from a bot. The bot token stays in a file on the server, optionally pinned to the Mattermost address.
- "Waiting for approval from" filter, "Approval" column, My page block and a "My approvals (n)" top-bar link.
- Redmine 6.1 and 7.0.
