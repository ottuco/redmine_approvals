import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, openTicket, uniqueSubject } from '../helpers/ticket';

test('6. final approval with "Assign to": one journal, panel collapses to "Approved"', async ({ as }) => {
  const sara = await as('sara');
  const id = await createTicket(sara, { subject: uniqueSubject('Assign flow'), needsApproval: true });

  const omar = await as('omar');
  await openTicket(omar, id);
  await new Panel(omar).approve();

  const lina = await as('lina');
  await openTicket(lina, id);
  const panel = new Panel(lina);
  await panel.expectWaiting('Lina Saleh', 1, 2);
  const box = await panel.open('approve');
  await expect(box.getByLabel('Next approver').locator('option:checked')).toHaveText('(nobody)');
  await expect(box.getByLabel('Assign to')).toBeVisible(); // nobody else is pending: this one is final
  await box.getByLabel('Assign to').selectOption({ label: 'Karim Aziz' });
  await panel.submitted('approve', box.getByRole('button', { name: 'Approve', exact: true }));

  await expect(panel.root).toContainText('Approved');
  await expect(panel.root).toContainText('2 of 2');
  await expect(panel.root).not.toContainText('Waiting on');
  await expect(panel.root.getByRole('button')).toHaveCount(0);

  // the assignee changed in the same journal as the approval note
  const entry = lina.locator('#history .journal', { hasText: 'Approved by Lina Saleh (2 of 2)' });
  await expect(entry).toHaveCount(1);
  await expect(entry).toContainText('Karim Aziz');
  await openTicket(lina, id);
  await expect(lina.locator('.assigned-to .value')).toContainText('Karim Aziz');
});
