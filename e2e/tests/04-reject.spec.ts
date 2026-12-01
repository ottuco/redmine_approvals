import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, openTicket, uniqueSubject } from '../helpers/ticket';

test('4. reject needs a reason; the requester sees it and asks again (round 2)', async ({ as }) => {
  const sara = await as('sara');
  const id = await createTicket(sara, { subject: uniqueSubject('Reject flow'), needsApproval: true });

  const omar = await as('omar');
  await openTicket(omar, id);
  const omarPanel = new Panel(omar);
  const box = await omarPanel.open('reject');
  const confirm = box.getByRole('button', { name: 'Confirm reject' });
  await expect(confirm).toBeDisabled();
  await box.getByLabel('Reason').fill('Rollback plan missing');
  await expect(confirm).toBeEnabled();
  await box.getByLabel('Reason').fill('   ');
  await expect(confirm).toBeDisabled(); // blanks are no reason
  await box.getByLabel('Reason').fill('Rollback plan missing');
  await omarPanel.submitted('reject', confirm);
  await expect(omarPanel.root).toContainText('Rejected by Omar Haddad');

  // the requester sees why, and can ask again
  await openTicket(sara, id);
  const panel = new Panel(sara);
  await expect(panel.root).toContainText('Rejected by Omar Haddad');
  await expect(panel.root).toContainText('Rollback plan missing');
  await expect(panel.root).toContainText('round 1');
  await expect(panel.opener('ask')).toHaveText('Ask again');
  await expect(sara.locator('#history')).toContainText('Rejected by Omar Haddad: Rollback plan missing');

  await panel.ask();
  await panel.expectWaiting('Omar Haddad', 0, 2); // round 2, the same people
  await expect(panel.root).not.toContainText('Rollback plan missing');
  await expect(sara.locator('#history .journal', { hasText: 'Approval requested from Omar Haddad, Lina Saleh' })).toHaveCount(2);
});
