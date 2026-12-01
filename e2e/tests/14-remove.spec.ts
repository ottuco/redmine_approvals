import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { PARALLEL_PROJECT } from '../helpers/users';
import { createTicket, journal, showNotesTab, uniqueSubject } from '../helpers/ticket';

test('14. the requester removes people still waiting with the x on their chip, down to the last one', async ({ as }) => {
  const sara = await as('sara');
  await createTicket(sara, { subject: uniqueSubject('Remove flow'), project: PARALLEL_PROJECT, needsApproval: true });
  await showNotesTab(sara);
  const panel = new Panel(sara);
  await panel.add('Nadia Farah');
  await panel.expectWaiting('Omar Haddad, Lina Saleh, Nadia Farah', 0, 3);

  await panel.remove('Omar Haddad');
  await panel.expectWaiting('Lina Saleh, Nadia Farah', 0, 2);
  await expect(journal(sara, 'Removed Omar Haddad as approver')).toBeVisible();

  // the x of somebody else switches the person and keeps the box open
  await panel.removeX('Lina Saleh').click();
  await panel.removeX('Nadia Farah').click();
  const box = panel.box('remove');
  await expect(box).toBeVisible();
  await expect(box.getByLabel('Remove', { exact: true }).locator('option:checked')).toHaveText('Nadia Farah');
  await panel.submitted('remove', box.getByRole('button', { name: 'Confirm remove' }));

  // the last person waiting cannot be removed: no x is left, Cancel is
  await panel.expectWaiting('Lina Saleh', 0, 1);
  await expect(panel.opener('remove')).toHaveCount(0);
  await expect(panel.opener('cancel')).toHaveCount(1);
});
