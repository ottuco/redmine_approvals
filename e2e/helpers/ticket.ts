import { expect, type Page } from '@playwright/test';
import { PROJECT } from './users';

let counter = 0;

// A subject nobody else uses, so tests (and repeated runs) find their own ticket in lists.
export function uniqueSubject(label: string): string {
  counter += 1;
  return `${label} ${Date.now().toString(36)}${counter}`;
}

// Fills the new-ticket form and creates the ticket; returns its id. The ticket page is open afterwards.
export async function createTicket(
  page: Page,
  opts: { subject: string; project?: string; needsApproval?: boolean },
): Promise<number> {
  await page.goto(`/projects/${opts.project ?? PROJECT}/issues/new`);
  await page.getByLabel('Subject').fill(opts.subject);
  if (opts.needsApproval) await page.getByLabel('Needs approval').check();
  await page.getByRole('button', { name: 'Create', exact: true }).click();
  await page.waitForURL(/\/issues\/\d+$/);
  await expect(page.getByRole('heading', { name: opts.subject })).toBeVisible();
  return Number(new URL(page.url()).pathname.split('/').pop());
}

export async function openTicket(page: Page, id: number): Promise<void> {
  await page.goto(`/issues/${id}`);
  await expect(page.locator('#content .subject').first()).toBeVisible();
}

// Selects the Notes tab (journals with a note only); the page keeps the tab when the panel redraws the history.
export async function showNotesTab(page: Page): Promise<void> {
  await page.locator('#history').getByRole('link', { name: 'Notes', exact: true }).click();
  await expect(page.locator('#tab-notes')).toHaveClass(/selected/);
}

// One journal entry of the history that contains the text.
export function journal(page: Page, text: string) {
  return page.locator('#history .journal', { hasText: text });
}

// Opens the edit form on the ticket page (the "Edit" link) and waits for it.
export async function openEditForm(page: Page): Promise<void> {
  await page.getByRole('link', { name: 'Edit', exact: true }).first().click();
  await expect(page.locator('#issue_status_id')).toBeVisible();
}

// Picks a status on the open edit form and waits for the form's AJAX refresh to land.
export async function pickStatus(page: Page, status: string): Promise<void> {
  const refreshed = page.waitForResponse((r) => /\/issues\/\d+\/edit\.js/.test(r.url()) && r.request().method() === 'POST');
  await page.locator('#issue_status_id').selectOption({ label: status });
  await refreshed;
}

export async function submitEditForm(page: Page): Promise<void> {
  await page.getByRole('button', { name: 'Submit', exact: true }).first().click(); // the conflict page has two
}

// Moves the ticket to a status through the edit form. Returns after the save was answered: the
// ticket page (success) or the form with its error box (refused).
export async function moveTo(page: Page, id: number, status: string): Promise<void> {
  await openTicket(page, id);
  await openEditForm(page);
  await pickStatus(page, status);
  await submitEditForm(page);
  await expect(page.locator('#flash_notice, #errorExplanation')).toBeVisible();
}
