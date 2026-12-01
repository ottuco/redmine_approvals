---
paths:
  - "test/**"
  - "e2e/**"
  - "bin/**"
---

# Tests

- Integration tests through real routes and pages (`Redmine::IntegrationTest`). Fake only the Mattermost HTTP boundary (`Approvals::Mattermost.transport`); never stub the plugin's own code.
- A test that guards a limit must fail without that limit (e.g. a too-big token file that would otherwise be a valid token).
- End-to-end specs create their own tickets and do not depend on order. The seed (`test/e2e_seed.rb`) runs only in development on SQLite with `E2E_SEED=1`.
