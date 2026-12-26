// Opt-in real provider check. No location permission, fixtures or saved vehicle data.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const chrome = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');
const url = process.argv[2] || 'http://127.0.0.1:8137/kal-route/';

(async () => {
  const browser = await chromium.launch({executablePath:chrome});
  try {
    for (const [width, height, city, query, expected] of [
      [390,844,/Delhi \(DTC/, '५३४', /recent bus positions/],
      [320,640,null, 'Esplanade', /Weekday timetable/],
    ]) {
      const ctx = await browser.newContext({viewport:{width,height},isMobile:true,hasTouch:true,timezoneId:'Asia/Kolkata'});
      const page = await ctx.newPage();
      page.setDefaultTimeout(16000);
      const tap = async locator => {
        await locator.first().tap();
        await page.waitForTimeout(500);
      };
      const text = pattern => page.getByText(pattern).first();
      const checks = [];
      page.on('request', req => {
        const uri = new URL(req.url());
        if (uri.hostname === 'api.reclaim.city') {
          checks.push(uri.pathname);
          assert(!uri.searchParams.has('lat') && !uri.searchParams.has('lon'));
          if (uri.searchParams.has('route')) assert.equal(uri.searchParams.get('route'),'534');
        }
      });
      try {
        await page.goto(url);
        await page.locator('#browse').click();
        await page.locator('flt-semantics-placeholder').first().evaluate(e=>e.click());
        await page.getByRole('button',{name:'Add place'}).first().waitFor();
        await tap(text(/Live transit/));
        await text(/Kolkata \(bus/).waitFor();
        if (city) {
          await tap(text(/Kolkata \(bus/));
          await tap(text(city));
        }
        assert.equal(checks.length,0);
        await tap(page.getByRole('textbox'));
        await page.keyboard.insertText(query);
        await page.waitForTimeout(500);
        await tap(text(city ? /Find buses/ : /Check departures/));
        await text(expected).waitFor();
        assert.equal(checks.length,1);
        if (city) {
          await tap(text(/GPS ·/));
          await text(/Reported position/).waitFor();
          console.log('PASS',width,'Delhi 534 live GPS, on-demand request, vehicle map');
        } else {
          assert.equal(await text(/Predicted arrivals/).count(),0);
          console.log('PASS',width,'Kolkata Esplanade timetable, no live claim');
        }
      } catch (e) {
        console.error('Lookup requests',checks);
        if (!checks.length) console.error((await page.locator('body').ariaSnapshot()).slice(0,1500));
        throw e;
      } finally { await ctx.close(); }
    }
  } finally { await browser.close(); }
})().catch(e=>{console.error(e.message.split('\n').slice(0,4).join('\n'));process.exitCode=1;});
