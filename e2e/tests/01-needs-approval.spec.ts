import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { PROJECT } from '../helpers/users';
import { uniqueSubject } from '../helpers/ticket';

test('1. new ticket with "Needs approval": approvers pre-filled, panel and history after create', async ({ as }) => {
  const sara = await as('sara');
  await sara.goto(`/projects/${PROJECT}/issues/new`);

  // the switch is off by default; ticking it shows the approvers from the project settings
  const needs = sara.getByLabel('Needs approval');
  await expect(needs).not.toBeChecked();
  await expect(sara.locator('#approval-switch-fields')).toBeHidden();
  await needs.check();
  await expect(sara.locator('#approval-switch-fields')).toBeVisible();
  await expect(sara.locator('#approval-switch .approval-tag-name')).toHaveText(['Omar Haddad', 'Lina Saleh']);

  const subject = uniqueSubject('Deploy fee table');
  await sara.getByLabel('Subject').fill(subject);
  await sara.getByRole('button', { name: 'Create', exact: true }).click();
  await sara.waitForURL(/\/issues\/\d+$/);

  const panel = new Panel(sara);
  await expect(panel.root).toBeVisible();
  await panel.expectWaiting('Omar Haddad', 0, 2);
  await expect(panel.root.locator('.approval-chip')).toHaveText([/Omar Haddad/, /Lina Saleh/]);
  await expect(sara.locator('#history')).toContainText('Approval requested from Omar Haddad, Lina Saleh');
});
