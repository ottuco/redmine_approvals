import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, moveTo, openTicket, uniqueSubject } from '../helpers/ticket';

test('3. locked statuses: refused while waiting, work statuses allowed, open after the final approval', async ({ as }) => {
  const sara = await as('sara');
  const id = await createTicket(sara, { subject: uniqueSubject('Lock flow'), needsApproval: true });

  const omar = await as('omar');
  await openTicket(omar, id);
  await new Panel(omar).approve(); // Lina is next

  const karim = await as('karim');
  await moveTo(karim, id, 'In Progress'); // not locked: allowed while the approval waits
  await expect(karim.locator('#flash_notice')).toBeVisible();
  await expect(karim.locator('.status.attribute .value')).toHaveText('In Progress');

  await moveTo(karim, id, 'Closed');
  await expect(karim.locator('#errorExplanation')).toContainText('Needs approval first: waiting on Lina Saleh');

  const lina = await as('lina');
  await openTicket(lina, id);
  await new Panel(lina).approve();
  await expect(new Panel(lina).root).toContainText('Approved');

  await moveTo(karim, id, 'Closed');
  await expect(karim.locator('#flash_notice')).toBeVisible();
  await expect(karim.locator('.status.attribute .value')).toHaveText('Closed');
});
