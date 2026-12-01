import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { PROJECT } from '../helpers/users';
import { createTicket, openTicket, uniqueSubject } from '../helpers/ticket';
import type { Page } from '@playwright/test';

async function removeBlockIfThere(page: Page) {
  await page.goto('/my/page');
  const block = page.locator('#block-approvals_waiting');
  if (await block.count()) {
    await block.getByRole('link', { name: 'Delete' }).click();
    await expect(block).toHaveCount(0);
  }
}

test('9. lists: Approval column, filter and My page block for the one waited on', async ({ as }) => {
  const sara = await as('sara');
  const subject = uniqueSubject('List flow');
  const id = await createTicket(sara, { subject, needsApproval: true });
  const omar = await as('omar');
  await openTicket(omar, id);
  await new Panel(omar).approve(); // now waiting on Lina, 1 of 2

  const lina = await as('lina');

  // the column, in a list that shows it
  await lina.goto(`/projects/${PROJECT}/issues?set_filter=1&f[]=status_id&op[status_id]=*&c[]=subject&c[]=approval&sort=id:desc`);
  const row = lina.locator('tr.issue', { hasText: subject });
  await expect(row.locator('td.approval')).toHaveText('Waiting on Lina Saleh · 1/2');

  // the filter: "Waiting for approval from" = me
  await lina.goto(`/projects/${PROJECT}/issues?set_filter=1&f[]=status_id&op[status_id]=*&c[]=subject&c[]=approval`);
  await lina.locator('#add_filter_select').selectOption({ label: 'Waiting for approval from' });
  await lina.locator('#tr_approval_waiting_on .values select').selectOption({ label: '<< me >>' });
  await lina.getByRole('link', { name: 'Apply' }).click();
  await expect(lina.locator('tr.issue', { hasText: subject })).toBeVisible();
  // tickets that wait on somebody else are not in it
  const other = await createTicket(sara, { subject: uniqueSubject('Not mine'), needsApproval: true });
  await lina.reload();
  await expect(lina.locator(`tr#issue-${other}`)).toHaveCount(0);

  // the My page block
  await removeBlockIfThere(lina);
  await lina.getByLabel('Add', { exact: true }).selectOption({ label: 'Waiting for my approval' });
  const block = lina.locator('#block-approvals_waiting');
  await expect(block).toBeVisible();
  await expect(block).toContainText('Waiting for my approval');
  await expect(block.getByRole('link', { name: subject })).toBeVisible();
  await expect(block.locator(`a[href="/issues/${other}"]`)).toHaveCount(0);
  await removeBlockIfThere(lina);
});
