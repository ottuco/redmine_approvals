import { expect, test } from '../helpers/session';
import { OTHER_PROJECT } from '../helpers/users';
import { createTicket, uniqueSubject } from '../helpers/ticket';

test('10. a project without the Approvals module shows nothing of it', async ({ as }) => {
  const sara = await as('sara');
  await sara.goto(`/projects/${OTHER_PROJECT}/issues/new`);
  await expect(sara.getByLabel('Subject')).toBeVisible();
  await expect(sara.getByLabel('Needs approval')).toHaveCount(0);
  await expect(sara.locator('#approval-switch')).toHaveCount(0);

  await createTicket(sara, { subject: uniqueSubject('No approvals here'), project: OTHER_PROJECT });
  await expect(sara.locator('#approval-panel')).toHaveCount(0);
  await expect(sara.locator('#content')).not.toContainText('Needs approval');

  // the project settings have no Approvals tab either
  await sara.goto(`/projects/${OTHER_PROJECT}/settings`);
  await expect(sara.getByRole('link', { name: 'Approvals', exact: true })).toHaveCount(0);
});
