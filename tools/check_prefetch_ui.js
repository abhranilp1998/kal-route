// Local-only GPS smoke against the optimized Pages build on 127.0.0.1:8137.
// Pass a saved Calcutta Transport 20261006 GTFS ZIP as the first argument.
// Simulated coordinates, permissions and storage belong to a disposable context.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const target = 'http://127.0.0.1:8137/kal-route/';
const gtfs = 'https://raw.githubusercontent.com/arkodeepg/calcutta-transport/main/gtfs/calcutta-transport-gtfs.zip';
const out = process.env.IT_SCREENSHOT_DIR;
const chrome = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');

(async () => {
  assert.ok(process.argv[2], 'Usage: node tools/check_prefetch_ui.js /path/to/20261006-gtfs.zip');
  const timetable = fs.readFileSync(process.argv[2]);
  // Use a local font including arrows so even fallback glyphs require no network.
  const font = process.env.IT_FONT_PATH || (process.platform === 'darwin'
    ? '/System/Library/Fonts/Supplemental/Arial.ttf' : '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  assert.ok(fs.existsSync(font), 'Set IT_FONT_PATH to a local TrueType fallback font');
  const browser = await chromium.launch({executablePath:chrome});
  const ctx = await browser.newContext({
    viewport:{width:390,height:844}, timezoneId:'Asia/Kolkata', serviceWorkers:'block',
    permissions:['geolocation'], geolocation:{latitude:22.567965,longitude:88.371104,accuracy:12},
  });
  const page = await ctx.newPage();
  page.setDefaultTimeout(15000);
  await page.clock.setFixedTime(new Date('2026-12-25T15:21:00+05:30'));
  const errors = [], unexpected = [];
  let reads = 0, feeds = 0;
  await page.exposeFunction('countLocationRead', () => reads++);
  await page.addInitScript(() => {
    // Chromium uses wall-clock timestamps for simulated fixes. Keep the browser
    // permission check and coordinates, but align the timestamp to the test clock.
    const geo = navigator.geolocation;
    const locate = geo.getCurrentPosition.bind(geo);
    geo.getCurrentPosition = (success,error,options) => {
      window.countLocationRead();
      locate(fix => success({coords:fix.coords,timestamp:Date.now()}),error,options);
    };
    geo.watchPosition = () => { throw new Error('Unexpected continuous location watch'); };
  });
  page.on('pageerror', error => {
    // Runtime Google Fonts downloads are deliberately blocked in this offline test.
    if (!error.message.includes('Failed to load font with url https://fonts.gstatic.com/s/a/')) {
      errors.push(error.message);
    }
  });
  const headers = {'Access-Control-Allow-Origin':'*'};
  await ctx.route('**/*', route => {
    const req = route.request();
    const url = new URL(req.url());
    if (/22\.567965|88\.371104/.test(req.url() + (req.postData() || ''))) {
      unexpected.push('Device coordinates in a network request');
      return route.abort();
    }
    if (url.href.startsWith(target)) return route.continue();
    if (url.href === gtfs && req.method() === 'GET') {
      feeds++;
      return route.fulfill({headers,body:timetable,contentType:'application/zip'});
    }
    const kit = url.pathname.match(/\/((?:chromium\/)?canvaskit\.(?:js|wasm))$/);
    if (url.hostname === 'www.gstatic.com' && kit) {
      const file = path.join(__dirname,'../app/build/pages/kal-route/canvaskit',kit[1]);
      return route.fulfill({headers,path:file});
    }
    if (url.hostname === 'fonts.gstatic.com') {
      if (url.pathname.startsWith('/s/a/')) return route.abort();
      return route.fulfill({headers,path:font,contentType:'font/ttf'});
    }
    unexpected.push(url.host);
    return route.abort();
  });

  const label = re => page.getByText(re).first();
  const button = name => page.getByRole('button',{name}).first();
  const toggle = page.getByRole('switch',{name:/Prepare nearby stops/});
  const overview = page.getByRole('group',{name:/NEAR YOU/});
  const pause = () => page.waitForTimeout(400);
  async function click(locator) {
    await locator.click();
    await pause();
  }
  async function launch() {
    const response = page.url() === 'about:blank' ? await page.goto(target) : await page.reload();
    assert.equal(response.status(),200);
    if (await page.locator("#choices[open]").count()) await page.locator("#browse").click();
    await page.locator('flt-semantics-placeholder').first().evaluate(e => e.click());
    await button(/Nearby stops/).waitFor();
    await pause();
  }
  async function home() {
    await button(/View stops/).waitFor();
    const summary = await page.locator('body').ariaSnapshot();
    for (const item of ['NEAR YOU','Sealdah','Under 50 m','Scheduled','15:25 IST','31831','Krishnanagar']) {
      assert.ok(summary.includes(item),item);
    }
  }
  async function shot(name) {
    if (!out) return;
    fs.mkdirSync(out,{recursive:true});
    await page.evaluate(() => {
      const flag = document.createElement('div');
      flag.style = 'position:fixed;bottom:0;left:0;right:0;text-align:center;background:#523807;color:white;font:600 13px/25px sans-serif;z-index:100';
      flag.innerText = 'SIMULATED GPS · 25 DEC 2026 · UI TEST';
      document.body.appendChild(flag);
    });
    await page.screenshot({path:path.join(out,name+'.png')});
  }
  try {
    await launch();
    assert.equal(await overview.count(),0);
    await click(button(/Nearby stops/));
    await button(/Use my location/).waitFor();
    assert.equal(reads,0,'Opening Nearby with permission must not prefetch by default');
    assert.equal(feeds,0);
    assert.equal(await toggle.getAttribute('aria-checked'),'false');
    await click(toggle);
    await button(/Change area/).waitFor();
    await click(button(/^Close$/));
    await home();
    await shot('prefetch-home');
    await click(button(/^Departures$/));
    await label(/Train 31831/).waitFor();
    await click(button(/^Close$/));
    await click(button(/View stops/));
    await button(/Change area/).waitFor();
    await click(button(/^Close$/));
    assert.equal(reads,1,'The nearby sheet and the home card reuse the same fix');
    assert.equal(feeds,1);

    // Losing permission while opted in must not trigger a new prompt on startup.
    await ctx.clearPermissions();
    await launch();
    await page.getByRole('group',{name:/Allow location|Location permission/}).waitFor();
    assert.equal(reads,1);
    assert.equal(feeds,1);
    await ctx.grantPermissions(['geolocation']);
    await launch();
    await home();
    assert.equal(reads,2,'One automatic fix after a restart with permission');
    assert.equal(feeds,2);
    await click(button(/View stops/));
    assert.equal(await toggle.getAttribute('aria-checked'),'true');
    await click(toggle);
    await button(/Use my location/).waitFor();
    await click(button(/^Close$/));
    assert.equal(await overview.count(),0);
    await launch();
    assert.equal(await overview.count(),0);
    assert.equal(reads,2,'Disabling must persist and prevent new reads');
    assert.equal(feeds,2);
    assert.deepEqual(unexpected,[]);
    assert.deepEqual(errors,[]);
    console.log('PASS · opt-in GPS, scheduled Sealdah departure, shared fix, permission loss, restart and opt-out');
  } catch(e) {
    console.error((await page.locator('body').ariaSnapshot()).slice(0,1800),{reads,feeds,errors,unexpected});
    await shot('prefetch-failed');
    throw e;
  } finally {
    await browser.close();
  }
})().catch(e => {console.error(e);process.exitCode = 1;});
