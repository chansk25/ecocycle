const fs = require('fs');
const path = require('path');
const { chromium } = require('C:/Users/chansk/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');

const output = path.resolve(__dirname, '../../EcoCycle_Local_Artifacts/captures/auth-screenshots');
fs.mkdirSync(output, { recursive: true });

async function enableSemantics(page) {
  await page.goto('http://127.0.0.1:8766', { waitUntil: 'networkidle' });
  const toggle = page.locator('flt-semantics-placeholder');
  if (await toggle.count()) {
    await toggle.evaluate(element => element.click());
  }
  await page.getByText('Welcome back', { exact: true }).waitFor();
  await page.waitForTimeout(450);
}

async function main() {
  const browser = await chromium.launch({
    executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe',
    headless: true,
  });
  const errors = [];
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1.5 });
  page.on('pageerror', error => errors.push(error.message));
  await enableSemantics(page);
  await page.screenshot({ path: path.join(output, '01-login.png') });
  await page.getByRole('button', { name: 'Create account', exact: true }).click();
  await page.getByText('One customer account for both EcoCycle services.', { exact: true }).waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: path.join(output, '02-register.png') });
  await enableSemantics(page);
  await page.getByRole('button', { name: 'Staff', exact: true }).click();
  await page.waitForTimeout(350);
  await page.screenshot({ path: path.join(output, '03-staff-login.png') });
  await page.getByRole('button', { name: 'Forgot password?', exact: true }).click();
  await page.getByText('Enter the email address linked to your account.', { exact: true }).waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: path.join(output, '04-forgot-password.png') });
  await page.locator('input').click();
  await page.locator('input').pressSequentially('customer@example.com');
  await page.getByRole('button', { name: 'Send verification code', exact: true }).click();
  await page.getByText('Check your inbox', { exact: true }).waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: path.join(output, '05-otp.png') });
  await page.locator('input').click();
  await page.locator('input').pressSequentially('123456');
  await page.getByRole('button', { name: 'Verify code', exact: true }).click();
  await page.getByText('Set a new password', { exact: true }).waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: path.join(output, '06-new-password.png') });
  await page.locator('input').nth(0).click();
  await page.locator('input').nth(0).pressSequentially('UpdatedPass9');
  await page.locator('input').nth(1).click();
  await page.locator('input').nth(1).pressSequentially('UpdatedPass9');
  await page.getByRole('button', { name: 'Update password', exact: true }).click();
  await page.getByText('Password updated', { exact: true }).waitFor();
  await page.waitForTimeout(450);
  await page.screenshot({ path: path.join(output, '07-success.png') });
  for (const viewport of [{ width: 320, height: 640 }, { width: 1440, height: 900 }]) {
    await page.setViewportSize(viewport);
    await enableSemantics(page);
    await page.screenshot({ path: path.join(output, `login-${viewport.width}.png`) });
    await page.getByRole('button', { name: 'Create account', exact: true }).click();
    await page.waitForTimeout(450);
    await page.screenshot({ path: path.join(output, `register-${viewport.width}.png`) });
  }
  const selectionPage = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1.5 });
  selectionPage.on('pageerror', error => errors.push(error.message));
  await enableSemantics(selectionPage);
  await selectionPage.locator('input').nth(0).click();
  await selectionPage.locator('input').nth(0).pressSequentially('customer@example.com');
  await selectionPage.locator('input').nth(1).click();
  await selectionPage.locator('input').nth(1).pressSequentially('GoodPass9');
  await selectionPage.getByRole('button', { name: 'Log in', exact: true }).click();
  await selectionPage.getByText('Choose your service', { exact: true }).waitFor();
  await selectionPage.waitForTimeout(450);
  await selectionPage.screenshot({ path: path.join(output, '08-service-choice.png') });
  for (const viewport of [{ width: 320, height: 640 }, { width: 1440, height: 900 }]) {
    await selectionPage.setViewportSize(viewport);
    await selectionPage.waitForTimeout(250);
    await selectionPage.screenshot({ path: path.join(output, `service-choice-${viewport.width}.png`) });
  }
  console.log(JSON.stringify({ screenshots: fs.readdirSync(output), browserErrors: errors }, null, 2));
  await browser.close();
  if (errors.length) process.exitCode = 1;
}

main().catch(error => { console.error(error); process.exit(1); });
