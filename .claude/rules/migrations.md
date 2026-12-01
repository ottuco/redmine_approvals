---
paths:
  - "db/migrate/**"
---

# Migrations

- Never edit or remove a released migration: sites have run it. Add a new numbered one (`NNN_description.rb`, `ActiveRecord::Migration[6.1]`), reversible with `change`.
- Check a new migration on both versions with `bin/test 6.1` and `bin/test 7.0` (the boot check migrates a fresh database).
