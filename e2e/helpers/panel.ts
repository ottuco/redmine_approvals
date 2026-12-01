import { expect, type Locator, type Page } from '@playwright/test';

type Action = 'approve' | 'reject' | 'swap' | 'add' | 'remove' | 'reorder' | 'cancel' | 'ask';

// The approval panel of the ticket page and its inline boxes. Everything is found by the plugin's own
// ids and data attributes, or by role, label and text; nothing depends on a theme.
export class Panel {
  readonly root: Locator;

  constructor(readonly page: Page) {
    this.root = page.locator('#approval-panel');
  }

  box(action: Action): Locator {
    return this.root.locator(`form[data-action="${action}"]`);
  }

  opener(action: Action): Locator {
    return this.root.locator(`[data-approval-open="${action}"]`);
  }

  async open(action: Action): Promise<Locator> {
    await this.opener(action).click();
    await expect(this.box(action)).toBeVisible();
    return this.box(action);
  }

  // The box is replaced by the redrawn panel when the answer arrives (success or refusal).
  async submitted(action: Action, button: Locator): Promise<void> {
    await button.click();
    await expect(this.box(action)).toBeHidden();
  }

  async approve(opts: { next?: string; assignTo?: string; note?: string } = {}): Promise<void> {
    const box = await this.open('approve');
    if (opts.next !== undefined) await box.getByLabel('Next approver').selectOption({ label: opts.next });
    if (opts.assignTo) await box.getByLabel('Assign to').selectOption({ label: opts.assignTo });
    if (opts.note) await box.getByLabel('Note').fill(opts.note);
    await this.submitted('approve', box.getByRole('button', { name: 'Approve', exact: true }));
  }

  async reject(reason: string): Promise<void> {
    const box = await this.open('reject');
    await box.getByLabel('Reason').fill(reason);
    await this.submitted('reject', box.getByRole('button', { name: 'Confirm reject' }));
  }

  // The plain "Ask for approval" link in the ticket's top action row (tickets with no approval yet).
  askLink(): Locator {
    return this.page.locator('#content > .contextual a.approval-ask-link');
  }

  // No approval yet: the top link opens the hidden box. After a cancel or a rejection: the panel button.
  async ask(): Promise<void> {
    if (await this.askLink().count()) {
      await this.askLink().click();
      await expect(this.box('ask')).toBeVisible();
    } else {
      await this.open('ask');
    }
    await this.submitted('ask', this.box('ask').getByRole('button', { name: 'Request approval' }));
  }

  async swap(out: string, replacement: string): Promise<void> {
    const box = await this.open('swap');
    await box.getByLabel('Replace').selectOption({ label: out });
    await box.getByLabel('With').selectOption({ label: replacement });
    await this.submitted('swap', box.getByRole('button', { name: 'Swap', exact: true }));
  }

  async add(person: string): Promise<void> {
    const box = await this.open('add');
    await box.getByLabel('Add approver').selectOption({ label: person });
    await this.submitted('add', box.getByRole('button', { name: 'Add', exact: true }));
  }

  // The x on the chip of a person still waiting.
  removeX(person: string): Locator {
    return this.root.getByRole('button', { name: `Remove ${person}`, exact: true });
  }

  // Clicks the x on a chip (the box opens with that person picked), then confirms.
  async remove(person: string): Promise<void> {
    await this.removeX(person).click();
    const box = this.box('remove');
    await expect(box.getByLabel('Remove', { exact: true }).locator('option:checked')).toHaveText(person);
    await this.submitted('remove', box.getByRole('button', { name: 'Confirm remove' }));
  }

  // Change order: drags the named waiting person in front of another one, then saves.
  async moveBefore(name: string, before: string): Promise<void> {
    const box = await this.open('reorder');
    await dragBefore(this.page, box.locator('.approval-tag', { hasText: name }), box.locator('.approval-tag', { hasText: before }));
    await this.submitted('reorder', box.getByRole('button', { name: 'Save order' }));
  }

  async cancel(): Promise<void> {
    const box = await this.open('cancel');
    await this.submitted('cancel', box.getByRole('button', { name: 'Cancel the approval' }));
  }

  async expectWaiting(name: string, done: number, total: number): Promise<void> {
    await expect(this.root).toContainText(`Waiting on ${name}`);
    await expect(this.root).toContainText(`${done} of ${total}`);
  }
}

// Drags a chip with the mouse (pointer events, as a finger would) onto the left edge of another chip.
export async function dragBefore(page: Page, chip: Locator, target: Locator): Promise<void> {
  const from = await chip.boundingBox();
  const to = await target.boundingBox();
  if (!from || !to) throw new Error('chip not visible');
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + 3, to.y + to.height / 2, { steps: 12 });
  await page.mouse.up();
}
