import { test as base, expect, type BrowserContextOptions, type Page } from '@playwright/test';
import { PASSWORD, USERS, type UserKey } from './users';

// Signs in through the login form.
export async function signIn(page: Page, who: UserKey): Promise<void> {
  await page.goto('/login');
  await page.getByLabel('Login').fill(USERS[who].login);
  await page.getByLabel('Password').fill(PASSWORD);
  await page.getByRole('button', { name: 'Login' }).click();
  await page.waitForURL((url) => !url.pathname.startsWith('/login'));
  // the sign-out link is there on every Redmine layout (in 7.0 it sits in the user menu)
  await expect(page.locator('a[href="/logout"]').first()).toBeAttached();
}

// Sessions by login, so each person signs in once per run (a context is cheap, a login is not).
const sessions = new Map<UserKey, NonNullable<BrowserContextOptions['storageState']>>();

type Fixtures = {
  // A page of its own browser context, signed in as that person. Several people (or the same one
  // twice) can be used in one test. Contexts are closed when the test ends.
  as: (who: UserKey) => Promise<Page>;
};

export const test = base.extend<Fixtures>({
  as: async ({ browser }, use) => {
    const opened: Array<{ close: () => Promise<void> }> = [];
    await use(async (who) => {
      const saved = sessions.get(who);
      const context = await browser.newContext(saved ? { storageState: saved } : {});
      opened.push(context);
      const page = await context.newPage();
      if (!saved) {
        await signIn(page, who);
        sessions.set(who, await context.storageState());
      }
      return page;
    });
    for (const context of opened) await context.close();
  },
});

export { expect };
