// Rebuild the launcher artwork from the maintained SVG using the project's
// Playwright dependency. Run "node tools/export_icons.js" with Chrome installed.
const {chromium} = require('playwright-core');
const fs = require('node:fs');
const path = require('node:path');
const app = path.join(__dirname, '..', 'app');
const svg = fs.readFileSync(path.join(app, 'web/icons/kal-route.svg')).toString('base64');
const res = 'android/app/src/main/res';
const outputs = [
  ['web/favicon.png', 32],
  ...[192, 512].flatMap(size => [
    ['web/icons/Icon-' + size + '.png', size],
    ['web/icons/Icon-maskable-' + size + '.png', size, true],
  ]),
  ...['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'].map((density, i) =>
    [res + '/mipmap-' + density + '/ic_launcher.png', [48, 72, 96, 144, 192][i]]),
];

(async () => {
  const browser = await chromium.launch(process.env.CHROME_PATH
    ? {executablePath: process.env.CHROME_PATH}
    : {channel: 'chrome'});
  try {
    const page = await browser.newPage();
    for (const [file, size, maskable] of outputs) {
      const png = await page.evaluate(async ({svg, size, maskable}) => {
        const source = new Image();
        source.src = 'data:image/svg+xml;base64,' + svg;
        await source.decode();
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = size;
        const ctx = canvas.getContext('2d', {alpha: false});
        const extra = maskable ? 0 : size / 10;
        ctx.drawImage(source, -extra, -extra, size + 2 * extra, size + 2 * extra);
        if (maskable) {
          // Verify every part of the mark lies inside the 80% safe diameter.
          const pixels = ctx.getImageData(0, 0, size, size).data;
          for (let i = 0; i < size * size; i++) {
            const x = i % size + 0.5 - size / 2;
            const y = Math.floor(i / size) + 0.5 - size / 2;
            if (Math.hypot(x, y) > size * 0.4 && pixels[4 * i] !== 17) {
              throw Error('Artwork outside the maskable icon safe area');
            }
          }
        }
        return canvas.toDataURL().split(',')[1];
      }, {svg, size, maskable});
      fs.writeFileSync(path.join(app, file), Buffer.from(png, 'base64'));
      console.log(size, file);
    }
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
