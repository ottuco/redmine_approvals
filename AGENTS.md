# Agent guide: Approvals for Redmine

A Redmine plugin (id `approvals`, folder `plugins/approvals`) for multi-person ticket approvals. Users and admins read `README.md`; this file is for people and coding agents changing the code.

## Layout

- `init.rb`: registration, version, permissions, settings defaults, patches. `lib/approvals/`: the logic (`flow.rb` rounds and actions, `notifier.rb` email and DMs, `mattermost.rb`, patches of `Issue`, `IssueQuery`, `ProjectsHelper`). `app/`: controllers, models (`ApprovalRound`, `ApprovalApprover`, `ApprovalProjectSetting`), views, the DM job. `db/migrate/`: never edit a released migration, add a new one.
- `test/integration/`: the tests. `test/e2e_seed.rb` and `e2e/`: Playwright end-to-end tests with fictional demo data.
- `bin/test`, `bin/e2e`: everything runs in Docker against a stock Redmine release; nothing is installed on the host.

## Rules

- It must run on Redmine 6.1 and 7.0: run `bin/test 6.1` and `bin/test 7.0` (both end with a production boot check) and `bin/e2e 6.1` for UI changes before saying a change is done. CI runs all of them.
- Tests are integration tests through real routes and pages. Fake only the Mattermost HTTP boundary (`Approvals::Mattermost.transport`); do not stub the plugin's own code.
- Every action that changes a round writes a journal note and goes through `Approvals::Flow`; notices are sent after the commit.
- Secrets: the Mattermost token is read only from the token file named in the settings, is never stored in the database, never logged (`[token]` in errors) and never sent to an address other than the one pinned in the file. Keep the token-file checks in `mattermost.rb` (plain file, at most 200 bytes, token format, pinned server).
- Log lines start with `approvals:` and are lowercase. User-facing text goes in `config/locales/en.yml`.
- No company-internal details (hosts, people's names, keys, internal processes) in code, tests, docs or commit messages. Demo data stays fictional.
- Keep `README.md` in step with behaviour (rules, permissions, notifications, setup).

## Release

1. Bump `version` in `init.rb`, add a `CHANGELOG.md` entry, update the version in `README.md` (install command and "Approvals x.y.z").
2. CI green on `main`.
3. Tag `vX.Y.Z` and create a GitHub release with the changelog entry.
