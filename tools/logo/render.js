// Малює значки з SVG у PNG. Запускається з tools/logo/make_logo.py.
const fs = require('fs');
const { chromium } = require('playwright');

(async () => {
  const jobs = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
  const browser = await chromium.launch();
  for (const job of jobs) {
    const page = await browser.newPage({
      viewport: { width: job.size, height: job.size },
      deviceScaleFactor: 1,
    });
    const svg = fs.readFileSync(job.svg, 'utf8');
    await page.setContent(
      `<html><body style="margin:0;background:transparent">${svg}</body></html>`
    );
    await page.screenshot({ path: job.png, omitBackground: true });
    await page.close();
  }
  await browser.close();
})();
