const fs = require('fs');
const path = require('path');
const { chromium } = require('C:/Users/chansk/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');

const output = path.resolve(__dirname, '../../EcoCycle_Local_Artifacts/captures/profile-screenshots');
fs.mkdirSync(output, { recursive: true });

async function main() {
  const browser = await chromium.launch({
    executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe',
    headless: true,
  });
  const errors = [];
  for (const viewport of [{ width: 390, height: 844 }, { width: 320, height: 640 }, { width: 1024, height: 768 }]) {
    const page = await browser.newPage({ viewport, deviceScaleFactor: 1 });
    page.on('pageerror', error => errors.push(error.message));
    await page.goto('http://127.0.0.1:8767', { waitUntil: 'networkidle' });
    const toggle = page.locator('flt-semantics-placeholder');
    if (await toggle.count()) await toggle.evaluate(element => element.click());
    await page.waitForTimeout(900);
    await page.screenshot({ path: path.join(output, `home-${viewport.width}.png`) });
    await page.getByText('Me', { exact: true }).last().click();
    await page.getByRole('button', { name: 'Edit profile photo' }).waitFor();
    await page.waitForTimeout(300);
    await page.screenshot({ path: path.join(output, `profile-${viewport.width}.png`) });
    await page.close();
  }
  await browser.close();
  console.log(JSON.stringify({ screenshots: fs.readdirSync(output), errors }, null, 2));
  if (errors.length) process.exitCode = 1;
}

main().catch(error => { console.error(error); process.exit(1); });
