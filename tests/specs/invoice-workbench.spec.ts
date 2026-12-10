import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';

const requiredDecision = 'Choose a review decision.';
const requiredNote = 'Enter a review note.';

function reviewHistory(page: Page) {
  return page.getByRole('region', { name: 'Review history' });
}

async function saveReview(page: Page) {
  const [response] = await Promise.all([
    page.waitForResponse(response => response.request().method() === 'POST'),
    page.getByRole('button', { name: 'Save review' }).click(),
  ]);
  return response;
}

async function expectAccessible(page: Page, view: string) {
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'])
    .analyze();
  const details = results.violations.map(({ id, nodes }) => ({
    rule: id,
    elements: nodes.map(({ target, failureSummary }) => ({ target, failureSummary })),
  }));
  await test.info().attach(`axe results - ${view}`, {
    body: JSON.stringify(results, null, 2),
    contentType: 'application/json',
  });
  expect(details).toEqual([]);
}

test('filters the exception queue and keeps the filter when paging', async ({ page }) => {
  await page.goto('/');
  const filter = page.getByRole('combobox', { name: 'Review status' });
  const table = page.getByRole('table', { name: /Exception results/ });
  const references = table.getByRole('rowheader');
  const statuses = table.locator('tbody tr td:last-child');

  await expect(references).toHaveCount(15);
  const unfiltered = await references.allTextContents();

  await filter.selectOption('Open');
  await page.getByRole('button', { name: 'Apply filter' }).click();
  await expect(page).toHaveURL(/status=Open/);
  await expect(statuses).toHaveText(Array(15).fill('Open'));
  const firstPage = await references.allTextContents();

  await page.getByRole('link', { name: 'Next page' }).click();
  await expect(page).toHaveURL(/before=\d+/);
  await expect(filter).toHaveValue('Open');
  await expect(references.first()).toBeVisible();
  const secondPage = await references.allTextContents();
  expect(secondPage.length).toBeGreaterThan(0);
  expect(secondPage.filter(reference => firstPage.includes(reference))).toEqual([]);
  await expect(statuses).toHaveText(secondPage.map(() => 'Open'));

  await page.getByRole('link', { name: 'First page' }).click();
  await expect(references).toHaveText(firstPage);
  await expect(filter).toHaveValue('Open');

  await page.getByRole('link', { name: 'Clear filter' }).click();
  await expect(filter).toHaveValue('');
  await expect(references).toHaveText(unfiltered);

  const search = page.getByRole('searchbox', { name: 'Invoice reference starts with' });
  await search.fill('inv-1044');
  await page.getByRole('button', { name: 'Apply filter' }).click();
  await expect(search).toHaveValue('inv-1044');
  await expect(references).toHaveText(['INV-10442', 'INV-10441', 'INV-10440']);

  await search.fill('INV-%');
  await page.getByRole('button', { name: 'Apply filter' }).click();
  await expect(page.getByText('No invoices match this view.')).toBeVisible();
});

test('validates required fields and records each accepted review in the history', async ({ page }) => {
  // INV-10441 and INV-10439 start open in the demo store. Each editing test owns one.
  await page.goto('/Review/41');
  await expect(page.getByRole('heading', { name: 'INV-10441' })).toBeVisible();
  const decision = page.getByRole('combobox', { name: 'Decision (required)' });
  const note = page.getByRole('textbox', { name: 'Review note (required)' });
  const summary = page.getByRole('group', { name: 'Review could not be saved' });
  const metrics = page.locator('dl');

  const invalid = await saveReview(page);
  expect(invalid.status()).toBe(200);
  await expect(summary).toBeFocused();
  await expect(summary).toContainText(requiredDecision);
  await expect(summary).toContainText(requiredNote);
  await expect(decision).toHaveAccessibleDescription(requiredDecision);
  await expect(note).toHaveAccessibleDescription(/Enter a review note\./);
  await expect(decision).toHaveAttribute('aria-invalid', 'true');
  await expect(note).toHaveAttribute('aria-invalid', 'true');
  await expect(metrics.getByText('Open', { exact: true })).toBeVisible();

  const heldNote = 'Requested an updated invoice from the supplier.';
  await decision.selectOption('Held');
  await note.fill(heldNote);
  const hold = await saveReview(page);
  expect(hold.status()).toBe(302);
  await expect(page.getByRole('status')).toHaveText('Review saved.');
  await expect(page.getByRole('status')).toBeFocused();
  await expect(metrics.getByText('Held', { exact: true })).toBeVisible();
  await expect(reviewHistory(page)).toContainText(heldNote);

  const clearedNote = 'The supplier confirmed the corrected invoice amount.';
  await decision.selectOption('Cleared');
  await note.fill(clearedNote);
  const clear = await saveReview(page);
  expect(clear.status()).toBe(302);
  await expect(page.getByText('This invoice has been cleared.')).toBeVisible();

  await page.reload();
  await expect(metrics.getByText('Cleared', { exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Save review' })).toHaveCount(0);
  await expect(reviewHistory(page)).toContainText(clearedNote);
  await expect(reviewHistory(page)).toContainText(heldNote);
});

test('rejects an outdated review and preserves its draft note for recovery', async ({ page, context }) => {
  await page.goto('/Review/39');
  const stale = await context.newPage();
  await stale.goto('/Review/39');

  const savedNote = 'Held while the allocation is confirmed.';
  await page.getByRole('combobox', { name: 'Decision (required)' }).selectOption('Held');
  await page.getByRole('textbox', { name: 'Review note (required)' }).fill(savedNote);
  const saved = await saveReview(page);
  expect(saved.status()).toBe(302);
  await expect(page.getByRole('status')).toHaveText('Review saved.');

  const unsavedNote = 'Draft based on the invoice before the hold.';
  await stale.getByRole('combobox', { name: 'Decision (required)' }).selectOption('Cleared');
  await stale.getByRole('textbox', { name: 'Review note (required)' }).fill(unsavedNote);
  const conflict = await saveReview(stale);
  expect(conflict.status()).toBe(409);
  const warning = stale.getByRole('group', { name: 'Review could not be saved' });
  await expect(warning).toBeFocused();
  await expect(warning).toContainText('Another review changed this invoice.');
  const draft = stale.getByRole('textbox', { name: 'Your unsaved review note' });
  await expect(draft).toHaveValue(unsavedNote);
  await expect(draft).not.toBeEditable();
  await expect(stale.getByRole('button', { name: 'Save review' })).toHaveCount(0);

  await stale.getByRole('link', { name: 'Reload invoice' }).click();
  await expect(stale.locator('dl').getByText('Held', { exact: true })).toBeVisible();
  await expect(stale.getByRole('textbox', { name: 'Review note (required)' })).toHaveValue('');
  await expect(reviewHistory(stale)).toContainText(savedNote);
  await expect(reviewHistory(stale)).not.toContainText(unsavedNote);
});

test('supports keyboard navigation and passes axe checks on the queue and review', async ({ page }) => {
  await page.goto('/?status=Open');
  await expectAccessible(page, 'queue');
  const skipLink = page.getByRole('link', { name: 'Skip to main content' });
  const firstInvoice = page.getByRole('rowheader').getByRole('link').first();

  await page.keyboard.press('Tab');
  await expect(skipLink).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('main')).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('combobox', { name: 'Review status' })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('searchbox', { name: 'Invoice reference starts with' })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('button', { name: 'Apply filter' })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('link', { name: 'Clear filter' })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('region', { name: /Exception results/ })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(firstInvoice).toBeFocused();
  const reference = await firstInvoice.innerText();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('heading', { name: reference })).toBeVisible();
  await expectAccessible(page, 'review');

  await page.keyboard.press('Tab');
  await expect(skipLink).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('main')).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('link', { name: 'Back to invoice exceptions' })).toBeFocused();
  const decision = page.getByRole('combobox', { name: 'Decision (required)' });
  await page.keyboard.press('Tab');
  await expect(decision).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('textbox', { name: 'Review note (required)' })).toBeFocused();
  await page.keyboard.press('Tab');
  await expect(page.getByRole('button', { name: 'Save review' })).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('group', { name: 'Review could not be saved' })).toBeFocused();
  await expectAccessible(page, 'review validation errors');
  await page.keyboard.press('Tab');
  await expect(decision).toBeFocused();
});
