import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { PARALLEL_PROJECT } from '../helpers/users';
import { createTicket, journal, showNotesTab, uniqueSubject } from '../helpers/ticket';

test('12. the requester adds Nadia to a waiting approval, then adds herself and counts at once', async ({ as }) => {
  const sara = await as('sara');
  await createTicket(sara, { subject: uniqueSubject('Add flow'), project: PARALLEL_PROJECT, needsApproval: true });
  await showNotesTab(sara);
  const panel = new Panel(sara);
  await panel.expectWaiting('Omar Haddad, Lina Saleh', 0, 2);

  await panel.add('Nadia Farah');
  await panel.expectWaiting('Omar Haddad, Lina Saleh, Nadia Farah', 0, 3);
  await expect(journal(sara, 'Added Nadia Farah as approver')).toBeVisible();

  // the requester in the list counts as approved, and the history says so; she gets no Approve button
  await panel.add('Sara Khan');
  await panel.expectWaiting('Omar Haddad, Lina Saleh, Nadia Farah', 1, 4);
  await expect(journal(sara, 'Approved by Sara Khan as requester (1 of 4)')).toBeVisible();
  await expect(panel.opener('approve')).toHaveCount(0);
  await expect(panel.opener('add')).toHaveCount(1); // Karim can still be added
});
