# Approvals for Redmine

[![CI](https://github.com/ottuco/redmine_approvals/actions/workflows/ci.yml/badge.svg)](https://github.com/ottuco/redmine_approvals/actions/workflows/ci.yml)

A Redmine plugin for multi-person ticket approvals: approve or reject in one or two clicks on the ticket page, every decision in the ticket history, status locks until the approval is complete, and notices by email and (optionally) Mattermost direct message. Redmine 6.1 or newer (tested on 6.1 and 7.0). MIT licensed. Made by [Ottu](https://ottu.com) for its own Redmine and shared as is.

Contents: What it does, Rules, Permissions, Notifications, **Install**, **Set up**, Upgrade, Uninstall, Development.

## What it does

A ticket can need approval from one or more people. Approving or rejecting takes one or two clicks in a panel on the ticket page, without a page reload. Every decision is written to the ticket history. A ticket cannot move into a locked status until its approval is complete. Approvers are told by email and Mattermost DM.

It adds to the existing trackers and workflows; it changes none of them. Projects without the "Approvals" module see no change.

## Rules

**Module per project.** "Approvals" is a project module. Subprojects use the settings of the nearest ancestor that has settings, unless they have their own.

**Project settings** (Project settings, tab "Approvals"; needs `manage_approvals`). They apply to every tracker in the project.

| Setting | Meaning |
|---|---|
| Switch on by default | "Needs approval" starts on for new tickets |
| Default approvers | Pre-filled on the switch, editable per ticket |
| Locked statuses | Statuses a ticket cannot move into while its approval is not approved |
| On full approval, move to | Optional status set by the final approval (only if the workflow lets the approving user make that move; otherwise skipped and noted on the ticket) |
| Approval order | "One at a time (in list order)" (default) or "All at once (everyone is asked together)". A round copies it when it starts, so changing it does not change a running round |

**Switch per ticket.** The new-ticket form shows "Needs approval" and an approvers picker. Existing tickets with no approval yet show no box: a plain "Ask for approval" link in the ticket's top action row (before "...") opens it, for people who may ask. Once a ticket has an approval in any state, the box shows under the ticket details as before (with "Ask again" or "Ask for approval" after a rejection or a cancel). The ticket's edit form has the switch too; it also sends which round it was drawn from, and when the round has changed since (someone used the panel meanwhile) the form's switch is ignored, so a stale form cannot cancel or start a round. The REST API sends no such marker and always acts. Locks and the status move apply only to tickets with an active round.

**Rounds and approvers.**
- A request is a *round* (`pending`, `approved`, `rejected`, `cancelled`). Each approver is a row (`pending`, `approved`, `rejected`, `replaced`).
- Who can be picked: active project members whose role has `view_approvals` (it opens the panel and every action) and who can see the ticket (private tickets, "own issues" roles). Anyone else is dropped from the list.
- The assignee doesn't matter; anyone in the list can approve any time. Only the person's own pending row counts: not whose turn it is, and not who the ticket is assigned to.
- One at a time: "Waiting on" is the first pending approver by position; only that person is notified.
- All at once: every pending approver is asked (email and DM) when the round starts and is waited on; the panel, the lock message and the list column name all of them ("Waiting on Omar, Lina"). Approving in between notifies nobody; the round completes when the last has approved. A swap notifies the new approver; "Ask again" and an added approver notify the new pending people.
- If the requester is in the list, their row is approved when the round starts, and the history says so ("Approved by Sara as requester (1 of 3)").
- Approve opens an inline box: "Next approver" (one at a time only; pre-filled with the next pending person; a pending person is moved up, a new person is added right after the decided rows, and is the one then waited on and notified), "Assign to" (final approval only), and an optional note. All at once has no "Next approver"; the final approval offers an optional "Add approver" instead (a new person, who is then asked). With nobody left pending, the round completes.
- Reject needs a reason. The round becomes `rejected` and the requester is notified. "Ask again" starts round n+1 with the same approvers (editable); old rounds stay in history.
- Swap: the requester or any approver replaces a pending approver with someone else (people on leave). Done by hand.
- Add approver: the requester or any approver adds someone to a waiting round. All at once, the new person is asked now; one at a time, they go last and are asked when their turn comes. The requester adding themself is approved on the spot, as above; when an approver adds the requester (or swaps them in), the requester gets a normal pending row and approves with the button.
- Order: the approver picker's tags can be dragged (or moved with the left/right arrow keys) before a round starts; the list order is the asking order one at a time.
- Change order (one at a time, at least two people still waiting): the requester, any approver of the round (not replaced) or someone with `manage_approvals` drags the people still waiting into a new order and saves. People who already approved stay first. If the first person waiting changes, they are notified; "Order changed: A → B" goes into the history. Refused if the people waiting changed since the box was drawn. All at once has no order to change.
- Remove approver (the x on the chip of a person still waiting): the requester or someone with `manage_approvals` takes one person out of a waiting round, without cancelling it. Their row becomes `replaced` with nobody in its place, so they leave the count and their "My approvals" list; they can be added again. The last person waiting cannot be removed (that would approve the round by itself): cancel instead. If they are waited on at that moment they are told; one at a time, the person whose turn it becomes is asked.
- Cancel (switch off): cancels the active round. Only the requester or someone with `manage_approvals`. Whoever is waited on at that moment is told.
- The assignee is never changed, except by the optional "Assign to" on the final approval.

**Locks.** A ticket whose latest round is `pending` or `rejected` cannot change into a locked status. This is an Issue validation, so it covers the ticket page, bulk edit, the Agile board, context menus and the REST API. Message: "Needs approval first: waiting on <name>" (all at once: every pending name, separated by commas). A ticket already in a locked status when a round starts stays there. Switching approval on in the same save that moves the ticket into a locked status is refused too, for new tickets as well. Known gap: Redmine core's "close duplicates" (closing a ticket closes its duplicates) uses `update_attribute`, which skips validations, so a duplicate can be moved into a locked status without approval.

**Ticket history.** Each action adds a journal note ("Approval requested from ...", "Approved by ... as requester (1 of 3)", "Approved by ... (2 of 3)", "Added ... as approver", "Order changed: ... → ...", "Rejected by ...: reason", "Swapped ... to ...", "Removed ... as approver", "Approval cancelled"). Redmine's normal "issue updated" mail (watchers, assignee) goes out for the outcomes (rejected, cancelled, final approval) and not for the steps our own targeted mails already cover ("Approval requested", intermediate "Approved by", "Swapped", "Removed"), so creating a ticket with the switch on sends no extra "updated" mail.

**Issue list.** Filter "Waiting for approval from" (value "me" works), column "Approval" ("Waiting on Omar, Lina · 1/3"), a My page block "Waiting for my approval", and a "My approvals (n)" link in the top bar, after My page, that opens the issue list with the same filters (open tickets waiting on me in active projects; no count when there are none). The link shows to logged-in users with `view_approvals` in any project; the count is one query per page. The filter matches any pending row of the user when the latest round is all at once, and the first pending row when it is one at a time.

## Permissions (module "Approvals")

| Permission | Allows |
|---|---|
| `view_approvals` | See the panel, the filter, the column, the My page block and the "My approvals" top-bar link |
| `request_approvals` | Turn the switch on, ask again, cancel own round, remove an approver from own round |
| `manage_approvals` | Project approval settings (opens the project settings page on its own, no `edit_project` needed); cancel any round, remove an approver from any round |

Approve and Reject need no permission: only the approver themself can approve or reject their own row. Swap and Add approver are allowed for the requester and the round's approvers; Change order also for `manage_approvals`. Remove approver follows Cancel, not Swap: an approver cannot remove another, since that lowers the number of approvals needed.

**Roles get none of these automatically.** After enabling the module on a project, grant the permissions to the roles in Administration, Roles and permissions (normally `view_approvals` wherever "View issues" is on, `request_approvals` for people who raise tickets, `manage_approvals` for project managers). Without `view_approvals` a role sees nothing.

## Notifications

| Event | Recipients | Email | Mattermost DM |
|---|---|---|---|
| Round started, or it is your turn | One at a time: the approver waited on. All at once: every pending approver | yes | yes |
| Approved (not last) | One at a time: the next approver waited on. All at once: nobody | yes | yes |
| Fully approved | Requester and assignee | yes | yes |
| Rejected | Requester | yes | yes |
| Swapped in | The new approver | yes | yes |
| Order changed | The new first person waiting, when it changed | yes | yes |
| Added | The new approver, once they are waited on (all at once: at once; one at a time: on their turn) | yes | yes |
| Removed | The removed person, if they are waited on at that moment ("No longer needs your approval"); one at a time, also the new first person waiting ("Approval needed") | yes | yes |
| Cancelled | Whoever is waited on at that moment ("Approval cancelled"): one at a time the first person waiting, all at once every pending approver | yes | yes |

- Known gap: "asked" is not stored, so Removed and Cancelled go by who is waited on now. One at a time, a person who got "Approval needed" and is no longer first in line (swapped in at a later position, or moved down by Change order) is not told when they are removed or the round is cancelled.
- A cancel also sends Redmine's own "issue updated" mail, so an approver who watches the ticket or is its assignee gets both.
- Email uses Redmine's mail settings (a Mailer subclass). The outcome journals also trigger Redmine's own "issue updated" mail (see Ticket history).
- Approvers are not added as watchers, and Redmine 7's native webhooks are not used (the plugin must also run on 6.1).
- No automatic reminders in v1.

### Mattermost

- Optional. DMs come from a Mattermost bot account. Each person is found by their Redmine email, so every user needs the same email in Mattermost.
- The server address and the path of the token file are set on the plugin settings page (see Set up). The bot's access token is a secret: it lives only in that file, never in the database, the repo or the logs. The file is read when a DM is sent, so swapping the bot means replacing the file, with no restart.
- The token file holds the token on its first line and, recommended, the server address on a second line. With the second line, the token is only ever sent to that address: someone who can change the plugin settings (any Redmine admin) cannot point the address at their own host to collect the token. A mismatch turns DMs off and logs `approvals: mattermost token file is for another server than the address setting`. The second line must match the setting exactly (a trailing `/` is ignored, letter case is not), and a file with more than two non-empty lines is refused as not a token. Without the second line, a warning `approvals: mattermost token file has no server line` is logged once a day.
- DMs are off, and email still goes out, when the address is empty or not `https://` (plain http only for this machine), or the file is missing, not a plain file, larger than 200 bytes, or does not hold a Mattermost token (26 lowercase letters and digits). The last check keeps the settings page from being used to send some other server file to another host; it is logged as `approvals: mattermost token file is not a token`, without the content.
- The address may include a path (`https://example.com/mattermost`).
- A DM is four API calls: the user by email, the bot itself (both cached for a day), the bot-to-person DM channel, then the post. A user with no Mattermost account (404) is skipped and logged as `approvals: mattermost no mattermost user for user <id>`.
- DMs are sent by a background job (`ApprovalsMattermostJob`, Redmine's default in-process queue), so a slow or dead Mattermost never holds up a page. The job gets only the user id and the text; its arguments are kept out of the log.
- A failed delivery is logged and never blocks the approval: `approvals: mattermost <step> http <code>` for a bad answer (step is `user`, `me`, `direct` or `post`), `approvals: mattermost delivery failed (Class: message)` otherwise, with the token blanked out.

## Install

Needs Redmine 6.1 or newer. No extra gems.

1. Put the plugin in `plugins/approvals` in the Redmine directory (the folder name must be `approvals`), owned by the user Redmine runs as:

       cd /path/to/redmine/plugins
       git clone --branch v1.0.0 https://github.com/ottuco/redmine_approvals.git approvals

   or download the release zip from the [Releases](https://github.com/ottuco/redmine_approvals/releases) page and unpack it as `plugins/approvals`.
2. Create the tables (as that user, in the Redmine directory):

       RAILS_ENV=production bundle exec rake redmine:plugins:migrate NAME=approvals

3. Restart Redmine. The plugin's assets are built at the first start, which takes a few seconds longer.
4. Check Administration > Plugins lists "Approvals 1.0.0".

Nothing changes for users until the module is enabled on a project.

## Set up

1. **Email.** Notices use Redmine's own mail settings (`config/configuration.yml`); check Administration > Settings > Email notifications > "Send a test email".
2. **Mattermost (optional).**
   1. In Mattermost (System Console > Integrations > Bot Accounts), create a bot and copy its access token. The bot looks people up by email, so it must be allowed to see emails: either System Console > Site Configuration > Users and Teams > "Show Email Address" is on, or the bot has a role that can read user emails. Without it every lookup fails and the log says `no mattermost user for user <id>`.
   2. Put the token, and on a second line the server address, in a file on the Redmine server, readable by Redmine and nobody else, for example:

          install -d -m 755 /etc/redmine
          umask 027 && cat > /etc/redmine/mattermost-bot-token     # line 1 the token, line 2 https://mattermost.example.com, then Ctrl-D
          chown root:<redmine group> /etc/redmine/mattermost-bot-token && chmod 640 /etc/redmine/mattermost-bot-token

   3. Administration > Plugins > Approvals > Configure: set "Mattermost address" (the same address as in the file) and "Token file" (the path above). No restart needed.
   4. Make sure every Redmine user has the same email in Mattermost.
3. **Roles.** Administration > Roles and permissions, section "Approvals": give `view_approvals` wherever "View issues" is on, `request_approvals` to people who raise tickets, `manage_approvals` to project managers (see Permissions). Roles get none of these automatically.
4. **Projects.** Per project: Settings > Modules, tick "Approvals"; then the "Approvals" tab: default approvers, locked statuses, optional status on full approval, approval order (see Rules). Subprojects use the nearest ancestor's settings unless they have their own.
5. **Try it.** On a ticket, "Ask for approval" (top action row), pick yourself and one colleague; check the colleague gets the email and DM, approves, and the ticket history shows both steps. If no DM arrives, look for `approvals: mattermost` in `log/production.log`.

## Upgrade

Move the old folder outside `plugins/` (a leftover folder there would be loaded too), put the new release in `plugins/approvals` (`git fetch --tags && git checkout v<new>` works too), run the migrate command from Install, restart. What changed: `CHANGELOG.md`.

## Uninstall

1. Disable the "Approvals" module on every project. The panel and the locks go away at once; data stays.
2. Drop the tables (every round and project setting is lost): the migrate command from Install with `VERSION=0`.
3. Delete the settings row: `RAILS_ENV=production bundle exec rails runner "Setting.where(name: 'plugin_approvals').delete_all"`, and the token file.
4. Remove `plugins/approvals` and restart straight away (the running app still has the plugin loaded and its tables are gone).

## Development

Everything runs in Docker; nothing is installed on the host. The scripts download a stock Redmine release (checksum-verified), add this plugin and use SQLite.

    bin/test 6.1        # Redmine 6.1 (default)
    bin/test 7.0        # Redmine 7.0
    bin/test 6.1 TEST=integration/approval_lock_test.rb
    bin/test 6.1 SERVER=1   # serve Redmine's fixtures with the plugin on http://localhost:3000 (admin / admin)
    bin/test 6.1 SERVER=1 SEED=e2e   # the same plus the demo data below: sign in as sara, omar, lina... to try it by hand

251 integration tests through the real routes; the only fake is the Mattermost HTTP endpoint. A full run (no `TEST=`) ends with a production boot check: the app must boot with `RAILS_ENV=production` (eager load), the patches must be in and the job must load (`BOOT=1` runs just that check).

### End-to-end tests

Playwright tests of the real screens, one spec per journey; they create their own tickets and do not depend on order.

    bin/e2e 6.1
    bin/e2e 7.0
    bin/e2e 6.1 GREP='3\.' REPEAT=3

`bin/e2e` serves the app with the demo data (`test/e2e_seed.rb`, loaded by `bin/test SERVER=1 SEED=e2e`) on a Docker network, runs `e2e/tests/*.spec.ts` in the Playwright image and exits with its exit code. Report: `e2e/playwright-report/index.html`; traces and screenshots of failures in `e2e/test-results`. `KEEP=1` leaves the seeded app running at http://127.0.0.1:3002 (stop it with `docker rm -f redmine-approvals-e2e-keep`).

The seed refuses to run unless it is in development on SQLite with `E2E_SEED=1` (set only by `bin/test SEED=e2e`), so it cannot touch a real database. Demo data (fictional): project "Payments Demo" (Approvals on, one at a time, default approvers Omar and Lina, locked Deploy and Closed), project "Engineering Demo" (same, all at once), project "Internal Tools" (module off). Everyone signs in with the test password `demo-pass-123`:

| Login | Person | Role in Payments Demo |
|---|---|---|
| `sara` | Sara Khan | Requester (also project settings) |
| `omar` | Omar Haddad | Approver |
| `lina` | Lina Saleh | Approver |
| `karim` | Karim Aziz | Developer |
| `nadia` | Nadia Farah | Approver (spare, for swaps) |


## Contributing and security

Issues and pull requests are welcome; please run `bin/test 6.1` and `bin/test 7.0` first. Security problems: see `SECURITY.md`.

## License

MIT, see `LICENSE`.
