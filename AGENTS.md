# Approvals for Redmine

A Redmine plugin (id `approvals`, folder `plugins/approvals`) for multi-person ticket approvals. Users and admins read `README.md`; this file is for people and coding agents changing the code.

## Layout

- `init.rb`: registration, version, permissions, settings defaults, patches.
- `lib/approvals/`: the logic (`flow.rb` rounds and actions, `notifier.rb` email and DMs, `mattermost.rb`, patches of `Issue`, `IssueQuery`, `ProjectsHelper`).
- `app/`: controllers, models (`ApprovalRound`, `ApprovalApprover`, `ApprovalProjectSetting`), views, the DM job. `db/migrate/`: schema.
- `test/integration/`: the tests. `test/e2e_seed.rb` and `e2e/`: Playwright end-to-end tests with fictional demo data.

## Commands

All in Docker against a stock Redmine release; nothing is installed on the host.

- `bin/test 6.1` and `bin/test 7.0`: integration tests plus a production boot check. `TEST=integration/<file>.rb` runs one file.
- `bin/e2e 6.1` (and `7.0`): browser tests. `KEEP=1` leaves the demo app on http://127.0.0.1:3002.
- `bin/test 6.1 SERVER=1`: Redmine's fixtures with the plugin on http://localhost:3000 (admin / admin). Add `SEED=e2e` for the demo people and projects (password in `test/e2e_seed.rb`), to try a change by hand.

## Rules

The rules live in `.claude/rules/`, one file per topic. A file's `paths` frontmatter lists the files it applies to; a file without `paths` applies everywhere. Read the matching rule files before changing code.
