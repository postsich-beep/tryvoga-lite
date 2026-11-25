// Знімає аркуш варіантів значка в PNG: node sheet.js <html> <png> [щільність].
const { chromium } = require('playwright');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 540, height: 900 }, deviceScaleFactor: Number(process.argv[4] || 1) });
  await page.goto('file://' + process.argv[2]);
  await page.screenshot({ path: process.argv[3], fullPage: true });
  await browser.close();
})();
