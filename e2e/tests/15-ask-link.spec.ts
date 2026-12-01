import { expect, test } from '../helpers/session';
import { Panel } from '../helpers/panel';
import { createTicket, uniqueSubject } from '../helpers/ticket';

test('15. a ticket with no approval shows no box, only a plain "Ask for approval" link in the top row', async ({ as }) => {
  const sara = await as('sara');
  await createTicket(sara, { subject: uniqueSubject('Ask link') });
  const panel = new Panel(sara);

  await expect(panel.root).toBeHidden();
  await expect(panel.askLink()).toHaveText('Ask for approval');
  await expect(sara.locator('#content > .contextual a.approval-ask-link + .drdn')).toHaveCount(1); // before "..."

  // the link opens the box with the picker, and closes it again
  await panel.askLink().click();
  await expect(panel.box('ask')).toBeVisible();
  await panel.askLink().click();
  await expect(panel.root).toBeHidden();

  await panel.ask();
  await panel.expectWaiting('Omar Haddad', 0, 2);
  await expect(panel.askLink()).toHaveCount(0);

  // a cancelled approval keeps its box, with the usual button to ask again
  await panel.cancel();
  await expect(panel.root).toBeVisible();
  await expect(panel.opener('ask')).toHaveText('Ask for approval');
  await expect(panel.askLink()).toHaveCount(0);
});
