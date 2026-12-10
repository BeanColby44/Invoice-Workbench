import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import { readFile } from 'node:fs/promises';

const invoiceHeader = 'InvoiceReference,PurchaseOrderReference,InvoiceAmount';
const reportHeader = 'InvoiceReference,Supplier,InvoiceAmount,OrderAmount,Variance,Status';
const usd = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' });

function batchRows(page: Page) {
  return page.getByRole('table', { name: 'Recent import batches' }).locator('tbody').getByRole('row');
}

async function importInvoices(page: Page, rows: string[]) {
  await page.getByLabel('Invoice CSV').setInputFiles({
    name: 'test-invoices.csv',
    mimeType: 'text/csv',
    buffer: Buffer.from([invoiceHeader, ...rows, ''].join('\r\n')),
  });
  const [response] = await Promise.all([
    page.waitForResponse(result => result.request().method() === 'POST'),
    page.getByRole('button', { name: 'Import invoices' }).click(),
  ]);
  return response.status();
}

async function downloadReportRows(page: Page) {
  const [download] = await Promise.all([
    page.waitForEvent('download'),
    page.getByRole('link', { name: 'Download CSV' }).click(),
  ]);
  expect(download.suggestedFilename()).toBe('invoice-exceptions.csv');
  const csv = await readFile(await download.path(), 'utf8');
  const [header, ...lines] = csv.trimEnd().split(/\r?\n/);
  expect(header).toBe(`\uFEFF${reportHeader}`);
  // The seeded Cedar supplier and the test references have no embedded commas.
  return lines.map(line => line.split(',').map(value => value.replace(/^"|"$/g, '')));
}

async function expectAccessible(page: Page) {
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'])
    .analyze();
  await test.info().attach('axe results', {
    body: JSON.stringify(results, null, 2),
    contentType: 'application/json',
  });
  expect(results.violations.map(({ id, nodes }) => ({
    rule: id,
    elements: nodes.map(({ target, failureSummary }) => ({ target, failureSummary })),
  }))).toEqual([]);
}

test('imports matches and variances, records a batch, and queues only the variance', async ({ page }) => {
  await page.goto('/');
  await page.getByRole('link', { name: 'Purchase orders' }).click();
  const orders = page.getByRole('table', { name: 'Purchase order register' });
  const cedarOrder = orders.getByRole('row', { name: /PO-1001/ });
  await expect(cedarOrder.getByRole('cell', { name: 'Cedar Office Supply' })).toBeVisible();
  await expect(cedarOrder.getByRole('cell', { name: '$125.00' })).toBeVisible();

  await page.getByRole('link', { name: 'Import invoices', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Invoice intake' })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Download invoice CSV template' })).toHaveAttribute('href', '/samples/invoice-upload.csv');
  const initialBatches = await batchRows(page).count();

  const status = await importInvoices(page, [
    'TST-INTAKE-MATCH,PO-1001,125.00',
    'TST-INTAKE-VARIANCE,PO-1002,200.00',
  ]);
  expect(status).toBe(302);

  const message = page.getByRole('status');
  await expect(message).toHaveText(/Batch \d+ imported\. 1 matched, 1 exceptions created\./);
  await expect(message).toBeFocused();
  await expect(batchRows(page)).toHaveCount(initialBatches + 1);
  const results = page.getByRole('table', { name: 'Imported invoice results' });
  const match = results.getByRole('row', { name: /TST-INTAKE-MATCH/ });
  const variance = results.getByRole('row', { name: /TST-INTAKE-VARIANCE/ });
  await expect(match.getByText('PO-1001', { exact: true })).toBeVisible();
  await expect(match.getByRole('cell', { name: 'Matched' })).toBeVisible();
  await expect(variance.getByText('$200.00', { exact: true })).toBeVisible();
  await expect(variance.getByText('$180.00', { exact: true })).toBeVisible();
  await expect(variance.getByRole('cell', { name: 'Exception' })).toBeVisible();
  await expectAccessible(page);

  await page.goto('/Intake');
  await expect(batchRows(page)).toHaveCount(initialBatches + 1);
  await page.goto('/?status=Open');
  await expect(page.getByRole('link', { name: 'TST-INTAKE-VARIANCE' })).toBeVisible();
  await expect(page.getByRole('link', { name: 'TST-INTAKE-MATCH' })).toHaveCount(0);
});

test('rejects an invalid batch and repeated references without committing partial rows', async ({ page }) => {
  await page.goto('/Intake');
  const initialBatches = await batchRows(page).count();
  const retryRow = 'TST-INTAKE-RETRY,PO-1001,150.00';
  const errors = page.getByRole('alert');

  const invalid = await importInvoices(page, [retryRow, 'TST-UNKNOWN-ORDER,PO-9999,20.00']);
  expect(invalid).toBe(400);
  await expect(errors.getByRole('heading', { name: 'Import could not be completed' })).toBeVisible();
  await expect(errors).toContainText(/Row 3:.*PO-9999/s);
  await expect(errors).toBeFocused();
  await expect(batchRows(page)).toHaveCount(initialBatches);
  await expectAccessible(page);

  await page.goto('/?status=Open');
  await expect(page.getByRole('link', { name: 'TST-INTAKE-RETRY' })).toHaveCount(0);

  await page.goto('/Intake');
  await importInvoices(page, [retryRow]);
  await expect(page.getByRole('status')).toContainText(/0 matched, 1 exceptions created/);
  await expect(batchRows(page)).toHaveCount(initialBatches + 1);

  await page.goto('/Intake');
  const replay = await importInvoices(page, [retryRow]);
  expect(replay).toBe(400);
  await expect(errors).toContainText(/TST-INTAKE-RETRY/);
  await expect(batchRows(page)).toHaveCount(initialBatches + 1);

  const duplicate = await importInvoices(page, ['TST-INTAKE-PARTIAL,PO-1002,200.00', retryRow.toLowerCase()]);
  expect(duplicate).toBe(400);
  await expect(errors).toContainText(/TST-INTAKE-RETRY/);
  await expect(batchRows(page)).toHaveCount(initialBatches + 1);

  await page.goto('/?status=Open');
  await expect(page.getByRole('link', { name: 'TST-INTAKE-RETRY' })).toHaveCount(1);
  await expect(page.getByRole('link', { name: 'TST-INTAKE-PARTIAL' })).toHaveCount(0);
});

test('reports and exports the current filtered exceptions after an import and review', async ({ page }) => {
  await page.goto('/Reports');
  await expect(page.getByRole('heading', { name: 'Operational reports' })).toBeVisible();
  await expect(page.getByRole('region', { name: 'Exceptions by status' })).toBeVisible();
  await page.getByRole('combobox', { name: 'Review status' }).selectOption('Open');
  const supplier = page.getByRole('searchbox', { name: 'Supplier' });
  await supplier.fill('Cedar');
  await page.getByRole('button', { name: 'Apply filters' }).click();
  await expect(page).toHaveURL(/status=Open/);
  await expect(supplier).toHaveValue('Cedar');
  const filteredReport = page.url();
  const supplierTable = page.getByRole('table', { name: 'Variance by supplier' });
  const cedarRow = supplierTable.getByRole('row', { name: /Cedar Office Supply/ });
  const exceptions = cedarRow.getByRole('cell', { name: /^\d[\d,]*$/ });
  const initialCount = Number((await exceptions.innerText()).replaceAll(',', ''));
  const netVariance = cedarRow.getByRole('cell').last();
  const initialVariance = Number((await netVariance.innerText()).replace(/[$,]/g, ''));

  await page.goto('/Intake');
  await importInvoices(page, ['TST-REPORT-VARIANCE,PO-1001,151.85']);
  await expect(page.getByRole('status')).toContainText(/0 matched, 1 exceptions created/);

  await page.goto(filteredReport);
  await expect(exceptions).toHaveText((initialCount + 1).toLocaleString('en-US'));
  await expect(netVariance).toHaveText(usd.format(initialVariance + 26.85));
  await expectAccessible(page);

  const invoiceRows = await downloadReportRows(page);
  expect(invoiceRows).toHaveLength(initialCount + 1);
  expect(invoiceRows.map(row => [row[1], row[5]])).toEqual(
    invoiceRows.map(() => ['Cedar Office Supply', 'Open']),
  );
  expect(invoiceRows).toContainEqual(['TST-REPORT-VARIANCE', 'Cedar Office Supply', '151.85', '125.00', '26.85', 'Open']);

  await page.goto('/?status=Open');
  await page.getByRole('link', { name: 'TST-REPORT-VARIANCE' }).click();
  await page.getByRole('combobox', { name: 'Decision (required)' }).selectOption('Cleared');
  await page.getByRole('textbox', { name: 'Review note (required)' }).fill('Resolved the purchase order variance.');
  await page.getByRole('button', { name: 'Save review' }).click();
  await expect(page.getByRole('status')).toHaveText('Review saved.');

  await page.goto(filteredReport);
  await expect(exceptions).toHaveText(initialCount.toLocaleString('en-US'));
  await expect(netVariance).toHaveText(usd.format(initialVariance));
  const remaining = await downloadReportRows(page);
  expect(remaining).toHaveLength(initialCount);
  expect(remaining.map(row => row[0])).not.toContain('TST-REPORT-VARIANCE');
});
