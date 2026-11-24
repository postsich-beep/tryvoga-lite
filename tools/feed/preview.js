// Знімок стрічки каналу в тому вигляді, у якому її показує застосунок:
// сторінка вебперегляду Telegram + скрипт упорядкування з app/lib/ui/channel_feed.dart.
// Запуск: node tools/feed/preview.js <канал> <файл.png>
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const source = fs.readFileSync(
  path.join(__dirname, '../../app/lib/ui/channel_feed.dart'),
  'utf8'
);
const count = source.match(/const feedPostCount = (\d+);/)[1];
const script = source
  .match(/const feedScript =\s*'''([\s\S]*?)''';/)[1]
  .replace('$feedPostCount', count);

(async () => {
  const [, , channel, output] = process.argv;
  const browser = await chromium.launch();
  const page = await browser.newPage({
    viewport: { width: 393, height: 700 },
    deviceScaleFactor: 1,
    userAgent:
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36',
  });
  await page.goto(`https://t.me/s/${channel}`, { waitUntil: 'load' });
  const before = await page.locator('.tgme_widget_message_wrap').count();
  await page.evaluate(script);
  await page.waitForTimeout(800);
  const after = await page.locator('.tgme_widget_message_wrap').count();
  const visibleLinks = await page
    .locator('.tgme_channel_download_telegram, .tgme_header, .tgme_footer')
    .evaluateAll((nodes) => nodes.filter((n) => n.offsetParent !== null).length);
  console.log(`дописів до: ${before}, після: ${after}, видимих кнопок переходу: ${visibleLinks}`);
  await page.screenshot({ path: output });
  await browser.close();
})();
