// Browser smoke test against the compiled application. All saved data and
// geolocation grants are confined to a disposable Chromium context.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs');

const target = process.argv[2] || 'http://127.0.0.1:8137/kal-route/';
const out = process.env.IT_SCREENSHOT_DIR;
const chrome = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');

(async () => {
  const browser = await chromium.launch({executablePath: chrome});
  const ctx = await browser.newContext({
    viewport: {width:390, height:844}, timezoneId: 'Asia/Kolkata', permissions:['geolocation'],
  });
  const page = await ctx.newPage();
  const errors = [];
  let feeds = 0;
  page.setDefaultTimeout(25000);
  page.on('pageerror', e => errors.push(e.message));
  page.on('response', r => {
    if (r.url().includes('gtfs.zip') && r.ok()) feeds++;
  });
  async function snapshot(name) {
    if (!out) return;
    fs.mkdirSync(out,{recursive:true});
    await page.screenshot({path:out+'/'+name+'.png'});
  }
  const pause = () => page.waitForTimeout(550);
  const label = re => page.getByText(re).first();
  async function semantics() {
    await page.locator('flt-semantics-placeholder').first().evaluate(e => e.click());
    await pause();
  }
  async function click(re) {
    await label(re).click();
    await pause();
  }
  async function scrollBy(delta) {
    await page.mouse.move(215, 616);
    await page.mouse.wheel(0, delta);
    await pause();
  }
  async function pin(name, latitude, longitude) {
    await ctx.setGeolocation({latitude,longitude});
    await click(/Add place/);
    // Let Flutter focus its editing element before inserting the name.
    // Filling the transient accessibility field can leave the controller empty.
    await page.getByRole('textbox',{name:/Name, e.g. Office/}).first().click();
    await pause();
    await page.keyboard.insertText(name);
    await pause();
    assert.ok((await page.locator('body').ariaSnapshot()).includes(name), 'Place name entered');
    await click(/Search or pick on map/);
    await page.getByRole('button',{name:/My location/}).first().click();
    await label(new RegExp(latitude.toFixed(5))).waitFor();
    await pause();
    await click(/Use this location/);
    await label(/Pin set/).waitFor();
    await page.getByRole('button',{name:/Add place/}).last().click();
    await pause();
  }
  // Simulated phone movement on the selected real timetable. A location is
  // a reading from the rider's device, never a vehicle or live service claim.
  async function followJourney(){
    const move = (latitude, longitude, accuracy=12) =>
      ctx.setGeolocation({latitude, longitude, accuracy});
    await move(22.52030,88.34680);
    await click(/^Start journey$/);
    await label(/Manual progress/).waitFor();
    await click(/^Use live location$/);
    await label(/Phone GPS/).waitFor();
    await snapshot('journey-following');
    await move(22.521,88.348,420);
    await label(/GPS is too approximate/).waitFor();
    await move(22.5001,88.322);
    await label(/Checking your position/).waitFor();
    await page.waitForTimeout(5200);
    await move(22.5011,88.321);
    await label(/Possibly off route/).waitFor();
    await snapshot('journey-away');
    await move(22.52030,88.34680);
    await label(/Possibly off route/).waitFor({state:'hidden'});
    await click(/^Pause location$/);
    await label(/Tracking paused/).waitFor();
    await move(22.58670,88.41710);
    assert.equal(await label(/Phone GPS/).count(),0);
    await click(/^Use live location$/);
    await label(/Finish journey/).waitFor();
    await label(/Location stopped/).waitFor();
    assert.equal(await label(/Phone GPS/).count(),0);
    assert.equal(await label(/Routes from here/).count(),0);
    await snapshot('journey-arrival');
    await click(/^Finish journey$/);
    await label(/^Start journey$/).waitFor();
    console.log('PASS · simulated phone GPS, poor accuracy, repeated deviation, recovery, pause, resume and arrival');
    await ctx.clearPermissions();
    await ctx.grantPermissions([], {origin:new URL(target).origin});
    await click(/^Start journey$/);
    await click(/^Use live location$/);
    await label(/Location denied/).waitFor();
    await click(/^Next stop$/);
    await label(/STOP 2 \//).waitFor();
    await click(/^End$/);
    await label(/^Start journey$/).waitFor();
    await ctx.grantPermissions(['geolocation']);
    console.log('PASS · browser location denial leaves manual progress available');
  }
  // Exercise the optional connection in the release UI using only intercepted
  // test data. The timetable still comes from Calcutta Transport. No fixture
  // is bundled with the app or used by the publication check.
  async function simulatedUpdates() {
    const fixture = 'https://test-feed.invalid/metro';
    const day = new Date(Date.now() + (24 + 5.5) * 3600000);
    const date = day.toISOString().slice(0,10);
    const when = new Date(date+'T09:10:00+05:30');
    const timestamp = Math.floor(when.valueOf()/1000);
    const service = ['sunday','weekdays','weekdays','weekdays','weekdays','weekdays','saturday'][day.getUTCDay()];
    await page.clock.setFixedTime(when);
    let requests = 0;
    await page.route(fixture, route => {
      requests++;
      return route.fulfill({
        status:200, headers:{'Access-Control-Allow-Origin':'*'},
        json:{
          header:{gtfsRealtimeVersion:'2.0',timestamp},
          entity:[{id:'test-metro',vehicle:{
            timestamp,position:{latitude:22.51812,longitude:88.34678},
            // On Sundays the alternate trip uses bus 3 then the Green Line.
            trip:{tripId:(service === 'sunday' ? 'metro_green_d0_' : 'metro_blue_d1_')+service,startDate:date.replaceAll('-',''),
              startTime:'09:00:00',scheduleRelationship:'UNSCHEDULED'},
          }}],
        },
      });
    });
    await scrollBy(-800);
    await page.getByRole('textbox',{name:/Live feed URL/}).click();
    await pause();
    await page.keyboard.insertText(fixture);
    await pause();
    await click(/Test feed/);
    await click(/Save feed/);
    await page.getByRole('button',{name:/Remove live feed/}).waitFor();
    assert.equal(requests,1);
    await page.goto(target+'#/tomorrow');
    await page.reload();
    await semantics();
    await label(/Today · 1 trip/).waitFor();
    await click(/College/);
    await page.getByRole('group',{name:/other service on this line/}).waitFor();
    await page.getByRole('button',{name:/Vehicle 22.51812, 88.34678/}).waitFor();
    assert.ok(requests>=2,'Feed read again on travel day');
    console.log('PASS · simulated feed setup, verification, save, restart and travel-day vehicle context');
  }
  try {
    assert.equal((await page.goto(target)).status(),200);
    await page.locator("#browse").click();
    await semantics();
    await page.getByRole("button",{name:"Try a sample trip"}).waitFor();
    assert.equal(feeds,0,'No timetable needed for startup');
    await snapshot('first-launch');
    await pin('Home',22.52030,88.34680);
    await label(/Add a destination/).waitFor();
    await pin('College',22.58670,88.41710);
    await click(/Add trip/);
    await label(/Leave time includes/).waitFor({state:'attached'});
    await pause();
    await snapshot('preview');
    // With only two pins, the instruction must appear above the trip sheet.
    await click(/Add a stop/);
    const needPin = label(/Save a third pin in Places/);
    await needPin.waitFor();
    await needPin.waitFor({state:'hidden'});
    const next = page.getByRole('button',{name:/Next route/}).first();
    if (await next.count()) {
      await next.click();
      await pause();
      await label(/ROUTES · 2\//).waitFor();
    }
    await scrollBy(520);
    await label(/No vehicle or delay feed connected/).waitFor();
    await snapshot('comparison');
    await click(/Plan it/);
    await label(/Timetable estimate/).waitFor();
    assert.equal(feeds,1,'Preview and save share one request');
    await snapshot('saved-trip');
    // Restart offline. The browser must recover the saved itinerary from
    // local data, without the public timetable or rider services.
    await ctx.setOffline(true);
    await page.reload();
    await semantics();
    await label(/Timetable estimate/).waitFor();
    await click(/College/);
    await label(/Set off/).waitFor();
    await snapshot('route');
    await ctx.setOffline(false);
    if (process.env.IT_JOURNEY==='1') await followJourney();
    await click(/All stops and times/);
    await scrollBy(230);
    await page.getByRole('group',{name:/waiting and boarding/}).first().waitFor();
    await snapshot('all-stops');
    await scrollBy(-600);
    await click(/All stops and times/);
    await page.route('**/*gtfs.zip', r => r.fulfill({status:503,body:'unavailable'}));
    await page.getByRole('button',{name:/Fetch route again/}).first().click();
    await label(/Showing the last saved route/).waitFor();
    await label(/Set off/).waitFor();
    await snapshot('feed-outage');
    await page.unroute('**/*gtfs.zip');
    await page.getByRole('button',{name:/Fetch route again/}).first().click();
    await label(/Route updated/).waitFor();
    assert.equal(feeds,2);
    await label(/Route updated/).waitFor({state:'hidden'});
    await page.goto(target+'#/settings');
    await pause();
    await scrollBy(560);
    await click(/Transit feeds/);
    await page.getByRole('group',{name:/Timetable only/}).waitFor();
    await snapshot('feed-settings');
    await scrollBy(585);
    await page.getByRole('group',{name:/routes scheduled/}).waitFor();
    await snapshot('feed-coverage');
    if (process.env.IT_SIMULATE_UPDATES === '1') await simulatedUpdates();
    assert.deepEqual(errors,[]);
    console.log('PASS · GPS pins, comparison, timetable, stops, save, reload, outage, retry and coverage');
  } catch(e) {
    console.error((await page.locator('body').ariaSnapshot()).slice(0,3000),errors);
    await snapshot('failed');
    throw e;
  } finally {
    await browser.close();
  }
})().catch(e => {console.error(e); process.exitCode = 1;});
