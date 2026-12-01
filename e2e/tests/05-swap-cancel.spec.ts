import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, journal, showNotesTab, uniqueSubject } from '../helpers/ticket';

test('5. the requester swaps Lina for Nadia, then cancels', async ({ as }) => {
  const sara = await as('sara');
  await createTicket(sara, { subject: uniqueSubject('Swap flow'), needsApproval: true });
  await showNotesTab(sara);
  const panel = new Panel(sara);

  await panel.swap('Lina Saleh', 'Nadia Farah');
  await panel.expectWaiting('Omar Haddad', 0, 2);
  await expect(panel.root.locator('.approval-people')).toContainText('Nadia Farah');
  await expect(panel.root.locator('.approval-people')).not.toContainText('Lina Saleh');
  await expect(journal(sara, 'Swapped Lina Saleh → Nadia Farah')).toBeVisible();

  await panel.cancel();
  await expect(panel.root).toContainText('Cancelled');
  await expect(panel.opener('approve')).toHaveCount(0);
  await expect(journal(sara, 'Approval cancelled')).toBeVisible();
});
