import type { Page } from '@playwright/test';
import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, openEditForm, openTicket, pickStatus, submitEditForm, uniqueSubject } from '../helpers/ticket';

// The edit form carries the round it was drawn from (issue[approval_seen]); when the round has moved on,
// its "Needs approval" switch is ignored. Redmine's own lock_version check normally stops a stale form
// first (any approval action writes a journal), so the second and third test remove lock_version from
// the form: that is the only way to reach the plugin's guard from a browser.

async function dropLockVersion(page: Page): Promise<void> {
  const field = page.locator('input[name="issue[lock_version]"]');
  await expect(field).toHaveCount(1);
  await field.evaluate((e) => e.remove());
}

test.describe('7. stale edit form', () => {
  test('status change redraws the form; the save meets Redmine\'s conflict page and keeps the round', async ({ as }) => {
    // the same requester in two browsers: A holds the edit form, B uses the panel
    const a = await as('sara');
    const b = await as('sara');
    const id = await createTicket(a, { subject: uniqueSubject('Stale form') });

    await openTicket(a, id);
    await openEditForm(a);
    await expect(a.getByLabel('Needs approval')).not.toBeChecked(); // drawn when no round existed

    await openTicket(b, id);
    const panelB = new Panel(b);
    await panelB.ask();
    await panelB.expectWaiting('Omar Haddad', 0, 2);

    // in A the status change redraws the form through AJAX: it must now show the round that waits
    await pickStatus(a, 'In Progress');
    await expect(a.getByLabel('Needs approval')).toBeChecked();
    await submitEditForm(a);
    // the approval request is a journal, so Redmine says the ticket changed meanwhile
    await expect(a.locator('.conflict')).toBeVisible();
    await a.getByLabel(/Apply my changes anyway/).check();
    await submitEditForm(a);
    await expect(a.locator('#flash_notice')).toBeVisible();
    await expect(a.locator('.status.attribute .value')).toHaveText('In Progress');

    // the round is still pending: not cancelled by the old form
    await new Panel(a).expectWaiting('Omar Haddad', 0, 2);
    await expect(a.locator('#history')).not.toContainText('Approval cancelled');
  });

  test('a round started in another browser is not cancelled by a form drawn before it', async ({ as }) => {
    const a = await as('sara');
    const b = await as('sara');
    const id = await createTicket(a, { subject: uniqueSubject('Stale started') });

    await openTicket(a, id);
    await openEditForm(a);
    await expect(a.getByLabel('Needs approval')).not.toBeChecked();

    await openTicket(b, id);
    await new Panel(b).ask();
    await new Panel(b).expectWaiting('Omar Haddad', 0, 2);

    // A changes only the subject (no AJAX redraw) and saves its old form, switch off
    const subject = uniqueSubject('Stale started, renamed');
    await a.locator('#issue_subject').fill(subject);
    await dropLockVersion(a);
    await submitEditForm(a);
    await expect(a.locator('#flash_notice')).toBeVisible();
    await expect(a.getByRole('heading', { name: subject })).toBeVisible();

    await new Panel(a).expectWaiting('Omar Haddad', 0, 2); // still pending
    await expect(a.locator('#history')).not.toContainText('Approval cancelled');
  });

  test('a round cancelled in another browser is not started again by a form drawn before it', async ({ as }) => {
    const a = await as('sara');
    const b = await as('sara');
    const id = await createTicket(a, { subject: uniqueSubject('Stale cancelled'), needsApproval: true });

    await openTicket(a, id);
    await openEditForm(a);
    await expect(a.getByLabel('Needs approval')).toBeChecked(); // drawn while the round waited

    await openTicket(b, id);
    await new Panel(b).cancel();
    await expect(new Panel(b).root).toContainText('Cancelled');

    // A saves its old form with the switch still on
    const subject = uniqueSubject('Stale cancelled, renamed');
    await a.locator('#issue_subject').fill(subject);
    await dropLockVersion(a);
    await submitEditForm(a);
    await expect(a.locator('#flash_notice')).toBeVisible();
    await expect(a.getByRole('heading', { name: subject })).toBeVisible();

    // no new round: the panel still says Cancelled and the history has one request only
    await expect(new Panel(a).root).toContainText('Cancelled');
    await expect(a.locator('#history .journal', { hasText: 'Approval requested from' })).toHaveCount(1);
  });
});
