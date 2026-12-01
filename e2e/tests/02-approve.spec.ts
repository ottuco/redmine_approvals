import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, journal, openTicket, showNotesTab, uniqueSubject } from '../helpers/ticket';

test('2. Omar approves: next approver pre-filled, no "Assign to", panel and notes update without reload', async ({ as }) => {
  const sara = await as('sara');
  const id = await createTicket(sara, { subject: uniqueSubject('Approve flow'), needsApproval: true });

  const omar = await as('omar');
  await openTicket(omar, id);
  await showNotesTab(omar);
  // a marker on the window: it vanishes if the page reloads
  await omar.evaluate(() => ((window as any).noReload = true));

  const panel = new Panel(omar);
  await panel.expectWaiting('Omar Haddad', 0, 2);
  const box = await panel.open('approve');
  await expect(box.getByLabel('Next approver').locator('option:checked')).toHaveText('Lina Saleh');
  await expect(box.getByLabel('Assign to')).toBeHidden();
  await panel.submitted('approve', box.getByRole('button', { name: 'Approve', exact: true }));

  await panel.expectWaiting('Lina Saleh', 1, 2);
  await expect(panel.opener('approve')).toHaveCount(0); // Omar has decided: no buttons for him
  await expect(journal(omar, 'Approved by Omar Haddad (1 of 2)')).toBeVisible();
  await expect(omar.locator('#tab-notes')).toHaveClass(/selected/); // still on the Notes tab
  expect(await omar.evaluate(() => (window as any).noReload)).toBe(true);
});
