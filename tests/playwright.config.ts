import { defineConfig, devices } from '@playwright/test';
import path from 'node:path';

const baseURL = 'http://127.0.0.1:5094';
const buildFlag = process.env.PLAYWRIGHT_NO_BUILD === '1' ? ' --no-build' : '';

export default defineConfig({
  testDir: './specs',
  // The application starts one shared in-memory store for the suite.
  workers: 1,
  forbidOnly: Boolean(process.env.CI),
  reporter: [
    ['list'],
    ['html', { open: 'never' }],
    ['junit', { outputFile: 'TestResults/junit.xml' }],
  ],
  outputDir: 'TestResults/playwright',
  use: {
    ...devices['Desktop Chrome'],
    baseURL,
    channel: process.env.PLAYWRIGHT_CHANNEL,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  webServer: {
    command: `dotnet run --project InvoiceWorkbench.csproj --no-launch-profile --configuration Release${buildFlag} --urls ${baseURL}`,
    cwd: path.resolve(__dirname, '..'),
    url: baseURL,
    timeout: 120_000,
    env: {
      ASPNETCORE_ENVIRONMENT: 'Production',
      DOTNET_ENVIRONMENT: 'Production',
      ConnectionStrings__Invoices: '',
    },
  },
});
