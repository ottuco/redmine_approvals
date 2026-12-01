import { expect, test } from '../helpers/session';
import { PROJECT } from '../helpers/users';
import type { Page } from '@playwright/test';

const SETTINGS = `/projects/${PROJECT}/settings/approvals`;

function form(page: Page) {
  return page.locator('#approval_settings_form');
}

async function statusBox(page: Page, name: string) {
  return form(page).getByLabel(name, { exact: true });
}

// Sets the tab to the given values and saves.
async function save(
  page: Page,
  v: { defaultOn: boolean; approvers: string[]; locked: string[]; moveTo: string },
): Promise<void> {
  await page.goto(SETTINGS);
  const picker = form(page).locator('.approval-picker');
  await form(page).getByLabel('Needs approval on by default').setChecked(v.defaultOn);
  // approvers: remove the ones not wanted, add the missing
  for (const tag of await picker.locator('.approval-tag').all()) {
    const name = (await tag.locator('.approval-tag-name').textContent())!.trim();
    if (!v.approvers.includes(name)) await tag.getByRole('button', { name: 'Remove' }).click();
  }
  const shown = await picker.locator('.approval-tag-name').allTextContents();
  for (const name of v.approvers.filter((n) => !shown.includes(n))) {
    await picker.getByLabel('+ add').selectOption({ label: name });
  }
  for (const status of ['New', 'In Progress', 'Deploy', 'Closed']) {
    await (await statusBox(page, status)).setChecked(v.locked.includes(status));
  }
  await form(page).getByLabel('On full approval, move to').selectOption({ label: v.moveTo });
  await form(page).getByRole('button', { name: 'Save' }).click();
  await expect(page.locator('#flash_notice')).toBeVisible();
}

const SEEDED = { defaultOn: false, approvers: ['Omar Haddad', 'Lina Saleh'], locked: ['Deploy', 'Closed'], moveTo: '' };

test.describe('8. settings tab', () => {
  // the other tests rely on the seeded values: put them back, whatever happened
  test.afterEach(async ({ as }) => {
    await save(await as('sara'), SEEDED);
  });

  test('shows the stored values; a change is saved and survives a reload', async ({ as }) => {
    const sara = await as('sara');
    await sara.goto(SETTINGS);
    await expect(form(sara).getByLabel('Needs approval on by default')).not.toBeChecked();
    await expect(form(sara).locator('.approval-tag-name')).toHaveText(['Omar Haddad', 'Lina Saleh']);
    await expect(await statusBox(sara, 'Deploy')).toBeChecked();
    await expect(await statusBox(sara, 'Closed')).toBeChecked();
    await expect(await statusBox(sara, 'New')).not.toBeChecked();
    await expect(await statusBox(sara, 'In Progress')).not.toBeChecked();

    await save(sara, { defaultOn: true, approvers: ['Omar Haddad', 'Nadia Farah'], locked: ['In Progress', 'Deploy'], moveTo: 'Deploy' });

    await sara.reload();
    await expect(form(sara).getByLabel('Needs approval on by default')).toBeChecked();
    await expect(form(sara).locator('.approval-tag-name')).toHaveText(['Omar Haddad', 'Nadia Farah']);
    await expect(await statusBox(sara, 'In Progress')).toBeChecked();
    await expect(await statusBox(sara, 'Deploy')).toBeChecked();
    await expect(await statusBox(sara, 'Closed')).not.toBeChecked();
    await expect(form(sara).getByLabel('On full approval, move to').locator('option:checked')).toHaveText('Deploy');

    // the new defaults reach the new-ticket form: on, with the new approvers
    await sara.goto(`/projects/${PROJECT}/issues/new`);
    await expect(sara.getByLabel('Needs approval')).toBeChecked();
    await expect(sara.locator('#approval-switch .approval-tag-name')).toHaveText(['Omar Haddad', 'Nadia Farah']);
  });
});
