const fs = require('fs');
const path = require('path');
const { chromium } = require('C:/Users/chansk/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright');

const output = path.resolve(__dirname, '../../EcoCycle_Local_Artifacts/captures/appraisal-screenshots');
fs.mkdirSync(output, { recursive: true });

async function main() {
  const browser = await chromium.launch({
    executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe',
    headless: true,
  });
  const errors = [];
  for (const width of [390, 320, 1024]) {
    const page = await browser.newPage({
      viewport: { width, height: width === 1024 ? 768 : 844 },
      deviceScaleFactor: 1,
    });
    page.on('pageerror', error => errors.push(error.message));
    await page.goto('http://127.0.0.1:8769', { waitUntil: 'networkidle' });
    const toggle = page.locator('flt-semantics-placeholder');
    if (await toggle.count()) await toggle.evaluate(element => element.click());
    await page.waitForTimeout(width === 1024 ? 8000 : 1900);
    await page.screenshot({ path: path.join(output, `appraisal-top-${width}.png`) });
    if (width === 390) {
      await page.mouse.click(180, 360);
      await page.waitForTimeout(400);
      await page.screenshot({ path: path.join(output, 'appraisal-brand-menu.png') });
      await page.mouse.click(80, 393);
      await page.waitForTimeout(700);
      await page.screenshot({ path: path.join(output, 'appraisal-model-options.png') });
      await page.mouse.click(160, 520);
      await page.waitForTimeout(450);
      await page.screenshot({ path: path.join(output, 'appraisal-variant-options.png') });
      await page.mouse.click(58, 547);
      await page.mouse.click(180, 610);
      await page.waitForTimeout(550);
      await page.screenshot({ path: path.join(output, 'appraisal-condition-top.png') });
      await page.mouse.move(190, 650);
      await page.mouse.wheel(0, 700);
      await page.waitForTimeout(300);
      await page.screenshot({ path: path.join(output, 'appraisal-condition-mid.png') });
    }
    await page.close();
  }
  await browser.close();
  console.log(JSON.stringify({ screenshots: fs.readdirSync(output), errors }, null, 2));
  if (errors.length) process.exitCode = 1;
}

main().catch(error => { console.error(error); process.exit(1); });
