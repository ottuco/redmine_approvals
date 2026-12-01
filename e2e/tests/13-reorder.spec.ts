import { expect, test } from '../helpers/session';
import { Panel, dragBefore } from '../helpers/panel';
import { PROJECT } from '../helpers/users';
import { journal, showNotesTab, uniqueSubject } from '../helpers/ticket';

test('13. drag approvers into order: on the new-ticket form, then the people still waiting', async ({ as }) => {
  const sara = await as('sara');
  await sara.goto(`/projects/${PROJECT}/issues/new`);
  await sara.getByLabel('Subject').fill(uniqueSubject('Reorder flow'));
  await sara.getByLabel('Needs approval').check();
  const tags = sara.locator('#approval-switch .approval-tag');
  const names = sara.locator('#approval-switch .approval-tag-name');
  await expect(names).toHaveText(['Omar Haddad', 'Lina Saleh']);

  // keyboard: Lina moves left of Omar, then back
  await tags.nth(1).focus();
  await sara.keyboard.press('ArrowLeft');
  await expect(names).toHaveText(['Lina Saleh', 'Omar Haddad']);
  await sara.keyboard.press('ArrowRight');
  await expect(names).toHaveText(['Omar Haddad', 'Lina Saleh']);

  // Nadia is added last, then dragged to the front: she is asked first
  await sara.locator('#approval-switch .approval-add').selectOption({ label: 'Nadia Farah' });
  await expect(names).toHaveText(['Omar Haddad', 'Lina Saleh', 'Nadia Farah']);
  await dragBefore(sara, tags.nth(2), tags.nth(0));
  await expect(names).toHaveText(['Nadia Farah', 'Omar Haddad', 'Lina Saleh']);
  await sara.getByRole('button', { name: 'Create', exact: true }).click();
  await sara.waitForURL(/\/issues\/\d+$/);

  await showNotesTab(sara);
  const panel = new Panel(sara);
  await panel.expectWaiting('Nadia Farah', 0, 3);
  await expect(journal(sara, 'Approval requested from Nadia Farah, Omar Haddad, Lina Saleh')).toBeVisible();

  // a running round: Lina goes first among the people still waiting
  await panel.moveBefore('Lina Saleh', 'Nadia Farah');
  await panel.expectWaiting('Lina Saleh', 0, 3);
  await expect(panel.root.locator('.approval-chip')).toHaveText([/Lina Saleh/, /Nadia Farah/, /Omar Haddad/]);
  await expect(journal(sara, 'Order changed: Lina Saleh → Nadia Farah → Omar Haddad')).toBeVisible();
});
