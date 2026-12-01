import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { PARALLEL_PROJECT } from '../helpers/users';
import { createTicket, moveTo, openTicket, uniqueSubject } from '../helpers/ticket';

test('11. all at once: both approvers are asked, Lina approves before Omar, it completes after Omar', async ({ as }) => {
  const sara = await as('sara');
  const id = await createTicket(sara, {
    subject: uniqueSubject('Parallel flow'),
    project: PARALLEL_PROJECT,
    needsApproval: true,
  });

  // before anyone decides: the pill names both, and both chips are highlighted
  const omar = await as('omar');
  await openTicket(omar, id);
  const omarPanel = new Panel(omar);
  await omarPanel.expectWaiting('Omar Haddad, Lina Saleh', 0, 2);
  await expect(omarPanel.root.locator('.approval-chip.approval-wait')).toHaveCount(2);

  // the lock names both
  const karim = await as('karim');
  await moveTo(karim, id, 'Closed');
  await expect(karim.locator('#errorExplanation')).toContainText('Needs approval first: waiting on Omar Haddad, Lina Saleh');

  // Lina approves first: no "Next approver" and no "Assign to" while Omar is still pending
  const lina = await as('lina');
  await openTicket(lina, id);
  const linaPanel = new Panel(lina);
  await linaPanel.expectWaiting('Omar Haddad, Lina Saleh', 0, 2);
  const linaBox = await linaPanel.open('approve');
  await expect(linaBox.getByLabel('Next approver')).toHaveCount(0);
  await expect(linaBox.getByLabel('Add approver')).toHaveCount(0);
  await expect(linaBox.getByLabel('Assign to')).toHaveCount(0);
  await linaPanel.submitted('approve', linaBox.getByRole('button', { name: 'Approve', exact: true }));
  await expect(linaPanel.root.locator('.approval-pill')).toHaveText('Waiting on Omar Haddad');
  await expect(linaPanel.root).toContainText('1 of 2');
  await expect(linaPanel.opener('approve')).toHaveCount(0); // Lina has decided

  // Omar was told nothing new and is still waited on; his is the final approval
  await openTicket(omar, id);
  await expect(omarPanel.root.locator('.approval-pill')).toHaveText('Waiting on Omar Haddad');
  const omarBox = await omarPanel.open('approve');
  await expect(omarBox.getByLabel('Next approver')).toHaveCount(0);
  await expect(omarBox.getByLabel('Add approver')).toBeVisible();
  await expect(omarBox.getByLabel('Assign to')).toBeVisible();
  await omarPanel.submitted('approve', omarBox.getByRole('button', { name: 'Approve', exact: true }));

  await expect(omarPanel.root).toContainText('Approved');
  await expect(omarPanel.root).toContainText('2 of 2');
  await expect(omarPanel.root).not.toContainText('Waiting on');

  // the lock lifted
  await moveTo(karim, id, 'Closed');
  await expect(karim.locator('#flash_notice')).toBeVisible();
});
