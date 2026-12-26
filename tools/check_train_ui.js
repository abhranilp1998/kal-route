// Local-only Playwright smoke. All train reports and the NTES site are simulated.
// Run against the optimized Pages build on 127.0.0.1:8137. Supply the reviewed
// 20261006 GTFS ZIP for a fully offline run. Otherwise only the timetable is fetched.
// IT_NTES_GATEWAY=1 uses port 8138, requires the ZIP, and expects the build
// compiled with --dart-define=NTES_GATEWAY=https://example.invalid/ntes.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const gateway = process.env.IT_NTES_GATEWAY === '1';
const target = 'http://127.0.0.1:'+(gateway ? '8138' : '8137')+'/kal-route/';
const gtfs = 'https://raw.githubusercontent.com/arkodeepg/calcutta-transport/main/gtfs/calcutta-transport-gtfs.zip';
const ntes = 'https://enquiry.indianrail.gov.in/mntes/';
const out = process.env.IT_SCREENSHOT_DIR;
const chrome = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');

(async () => {
  const timetable = process.argv[2] ? fs.readFileSync(process.argv[2]) : null;
  if (gateway) assert.ok(timetable,'Supply the saved 20261006 GTFS ZIP as the first argument');
  const font = process.env.IT_FONT_PATH || (process.platform === 'darwin'
    ? '/System/Library/Fonts/Supplemental/Arial.ttf' : '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  const browser = await chromium.launch({executablePath:chrome});
  const ctx = await browser.newContext({
    viewport:{width:390,height:844}, timezoneId:'Asia/Kolkata', serviceWorkers:'block',
  });
  const page = await ctx.newPage();
  const errors = [], requests = [], links = [];
  page.setDefaultTimeout(12000);
  page.on('pageerror',e=>{
    if (!e.message.includes('Failed to load font with url https://fonts.gstatic.com/s/a/')) errors.push(e.message);
  });
  // Never write test values to the host clipboard.
  await page.addInitScript(()=>{
    const exec = document.execCommand.bind(document);
    document.execCommand = (command,...args) => command === 'copy' ? false : exec(command,...args);
    Object.defineProperty(navigator,'clipboard',{value:{writeText:async value=>{window.numberCopied=value;}}});
  });
  const today = timetable ? '2026-12-25' : new Date(Date.now()+5.5*3600000).toISOString().slice(0,10);
  const when = new Date(today+'T22:05:00+05:30');
  let epoch = when.getTime(), officialStatus = 200, lokoStatus = 200, state = 'atStation';
  async function advance(minutes) {
    epoch = when.getTime()+minutes*60000;
    await page.clock.setFixedTime(new Date(epoch));
  }
  await advance(0);
  const time = t => Date.parse(today+'T'+t+':00+05:30')/1000;
  const headers = {'Access-Control-Allow-Origin':'*'};
  const official = {url:'https://example.invalid/ntes',method:'POST',body:{version:1,number:'34164',date:today}};
  const loko = {url:'https://lokox.devh.in/api/v1/train/live/status',method:'POST',body:{train_number:'34164',date:today}};
  const board = {url:'https://lokox.devh.in/api/v1/station/live',method:'POST',body:{station:'SDAH',hrs:3}};
  let boardPlatform = '4';
  await ctx.route('**/*', route=>{
    const req = route.request();
    const url = new URL(req.url());
    if (url.href.startsWith(target)) return route.continue();
    if (url.href === gtfs && req.method() === 'GET') {
      if (!timetable) return route.continue();
      return route.fulfill({headers,body:timetable,contentType:'application/zip'});
    }
    const kit = url.pathname.match(/\/((?:chromium\/)?canvaskit\.(?:js|wasm))$/);
    if (url.hostname === 'www.gstatic.com' && kit) {
      const file = path.join(__dirname,'../app/build',gateway?'ntes-test':'pages','kal-route/canvaskit',kit[1]);
      return route.fulfill({headers,path:file});
    }
    if (url.hostname === 'fonts.gstatic.com') {
      if (url.pathname.startsWith('/s/a/')) return route.abort();
      return route.fulfill({headers,path:font,contentType:'font/ttf'});
    }
    if (url.href === ntes && req.method() === 'GET') {
      links.push(url.href);
      return route.fulfill({contentType:'text/html',body:'<title>Simulated NTES</title>'});
    }
    if (url.href === board.url) {
      requests.push({url:url.href,method:req.method(),body:req.postDataJSON()});
      const date = when.toLocaleDateString('en-GB',{timeZone:'Asia/Kolkata',dateStyle:'medium'});
      return route.fulfill({headers,json:{station:{code:'SDAH'},trains:[{
        number:'34164',from_code:'SDAH',to_code:'KBGB',from_stop:{stn_code:'SDAH',platform:'9'},
        live_data:{train_no:'34164',startDate:date,scheduled_departure:today+'T22:04:00+05:30',
          arrived:true,departed:false,cancelled:false,diverted:false,platform:boardPlatform,
          last_update_isodate:new Date(epoch-5000).toISOString(),
          actDep:'22:11, '+date.slice(0,-5),delay_in_departure:'00:07'},
      }]}});
    }
    if (url.href === official.url || url.href === loko.url) {
      requests.push({url:url.href,method:req.method(),body:req.postDataJSON()});
      if (url.href === official.url) {
        const observedAt = epoch-5000;
        const cancelled = state === 'cancelled';
        return route.fulfill({status:officialStatus,headers,json:{
          ...official.body,source:'NTES',origin:'SDAH',terminus:'KBGB',observedAt,state,delayMinutes:3,
          calls:[
            {station:'SDAH',progress:cancelled?'skipped':state==='running'?'departed':'arrived',
              scheduledDeparture:time('22:04')*1000,updatedAt:observedAt,expectedDeparture:time('22:07')*1000,platform:'2'},
            {station:'KBGB',progress:cancelled?'skipped':'pending',
              scheduledArrival:time('22:56')*1000,updatedAt:observedAt,expectedArrival:time('23:00')*1000,platform:'5'},
          ],
        }});
      }
      return route.fulfill({status:lokoStatus,headers,json:{
        start_date:today.split('-').reverse().join('-'),running_status:'running',delay:7,
        curStn:'SDAH',lat:22.5678,lng:88.371,eta:true,lastUpdateIsoDate:gateway?new Date(epoch).toISOString():when.toISOString(),
        days_schedule:[
          {station_code:'SDAH',stops:true,sch_departure_tm:time('22:04'),actual_departure_tm:time('22:11'),platform:'4'},
          {station_code:'KBGB',stops:true,sch_arrival_tm:time('22:56'),actual_arrival_tm:time('23:01'),platform:'1A'},
        ],
      }});
    }
    errors.push('Unexpected request to '+url.hostname);
    return route.abort();
  });
  const pause = ()=>page.waitForTimeout(480);
  const button = name=>page.getByRole('button',{name}).first();
  const click = async locator => {await locator.click();await pause();};
  async function shot(name) {
    if (!out) return;
    fs.mkdirSync(out,{recursive:true});
    await page.screenshot({path:out+'/'+(gateway?'ntes-':'train-')+name+'.png'});
  }
  async function expectScreen(items, absent) {
    const text = await page.locator('body').ariaSnapshot();
    for (const item of items) assert.ok(text.includes(item),item);
    if (absent) assert.doesNotMatch(text,absent);
  }
  async function checkAgain(minutes, expected) {
    await advance(minutes);
    await click(button(/^Check again$/));
    assert.deepEqual(requests.splice(0),expected);
  }
  async function openHandoff({denied=false}={}) {
    if (denied) await page.evaluate(()=>{
      window.numberCopied = null;
      navigator.clipboard.writeText = async ()=>{throw new DOMException('Simulated denial','NotAllowedError');};
    });
    await click(button(/Copy 34164 & open NTES/));
    assert.deepEqual(links.splice(0),[ntes]);
    assert.equal(await page.evaluate(()=>window.numberCopied),denied?null:'34164');
    for (const popup of ctx.pages()) if (popup !== page) await popup.close();
    await expectScreen([denied?'Couldn’t copy. Enter 34164 in NTES.':'Copied train 34164']);
  }
  const lokoItems = ['7 min late','22:11','23:01','Platform 4 (listed)','Platform 1A (listed)',
    'Train data by Loko','Reported area · OpenStreetMap','Listings can differ from NTES'];
  try {
    await page.goto(target);
    await page.locator("#browse").click();
    await page.locator('flt-semantics-placeholder').first().evaluate(e=>e.click());
    await click(button(/Local trains/));
    await click(page.getByRole('textbox').first());
    await page.keyboard.insertText('34164');
    await pause();
    await shot('search');
    await click(page.getByText(/Train 34164/).first());
    const check = button(gateway?/^Check NTES$/:/^Check train$/);
    await check.waitFor();
    await shot('check');
    await expectScreen(['Spot Your Train','Indian Railways · NTES','Copy 34164',
      'Paste 34164 and select the start date '+when.toLocaleDateString('en-GB',{timeZone:'Asia/Kolkata',dateStyle:'medium'})],
      /pilot/);
    assert.deepEqual(links,[]);
    await openHandoff();
    assert.deepEqual(requests,[],'No status lookup before an explicit in-app check');
    if (out) {
      await page.getByText('Copied train 34164',{exact:true}).waitFor({state:'hidden'});
      await pause();
    }
    await click(check);
    assert.deepEqual(requests.splice(0),[gateway?official: loko]);
    await page.evaluate(()=>{
      const flag=document.createElement('div');
      flag.style='position:fixed;bottom:0;left:0;right:0;text-align:center;background:#523807;color:white;font:600 13px/25px sans-serif;z-index:100';
      flag.innerText='SIMULATED TRAIN REPORT · UI TEST';
      document.body.appendChild(flag);
    });
    if (out && !gateway) {
      await page.mouse.move(200,520);
      await page.mouse.wheel(0,136);
      await pause();
    }
    await shot('simulated');
    if (gateway) {
      await expectScreen(['At station · Last report at Sealdah (SDAH) · 3 min late',
        'Board · Expected 22:07 · 3 min late · Platform 2 (expected)',
        'Exit · Expected 23:00 · 4 min late · Platform 5 (expected)',
        'NTES · Reported 22:04:55 · Fetched 22:05:00 IST','Platforms can change.'],
        /Train data by Loko|Fallback · Loko/);
      officialStatus = 503;
      await checkAgain(0,[official]);
      await expectScreen(['Refresh failed. Showing the previous check.','Platform 2 (expected)'],/Fallback · Loko/);
      officialStatus = 403;
      await checkAgain(2,[official,loko]);
      await expectScreen(['NTES unavailable. Fallback · Loko',...lokoItems],/Platform 2|Platform 5|NTES · Reported/);
      await shot('fallback');
      officialStatus = 503;
      lokoStatus = 403;
      await checkAgain(4,[official,loko]);
      await expectScreen(['Access was declined','Rail enquiry · 139'],/Platform [1-9]|Expected 2|Reported area/);
      await shot('unavailable');
      officialStatus = lokoStatus = 200;
      state = 'running';
      await checkAgain(6,[official]);
      await expectScreen(['Running · Last report at Sealdah','Platform 5 (expected)'],/Platform 2|Board · Expected|Fallback · Loko/);
      officialStatus = 422;
      await checkAgain(8,[official]);
      await expectScreen(['Couldn’t match this run to the timetable'],/Fallback · Loko|Platform [1-9]/);
      officialStatus = 200;
      state = 'cancelled';
      await checkAgain(10,[official]);
      await expectScreen(['Cancelled','NTES · Reported'],/Fallback · Loko|Platform [1-9]|min late|Expected 2/);
      await shot('cancelled');
    } else {
      await expectScreen([...lokoItems,'RailCore · SDAH station board','Spot Your Train','Copy 34164'],/pilot|Check NTES/);
      await click(button(/Check SDAH departures with Loko/));
      assert.deepEqual(requests.splice(0),[board]);
      await expectScreen(['Expected 22:11 · 7 min late','Reported platform 4','Train data by Loko'],/Reported platform 9/);
      await shot('board');
      boardPlatform = '6';
      await click(button(/Refresh board/));
      assert.deepEqual(requests.splice(0),[board]);
      await expectScreen(['station and train reports disagree'],/Reported platform [0-9]/);
      await shot('board-conflict');
      await click(page.getByRole('button',{name:'Close',exact:true}).last());
      await expectScreen(['station and train reports disagree'],/Platform 4 \(listed\)|Board · Expected/);
      await checkAgain(0,[]); // Repeated tap reuses the recent report.
      await expectScreen(['station and train reports disagree'],/Platform 4 \(listed\)/);
      await checkAgain(5,[loko]);
      await expectScreen(['Last known · Sealdah (SDAH)','7 min late at that time','Reported 22:05:00',
        'Fetched 22:10:00','No current report','Train data by Loko','Copy 34164'],
        /Platform 4|Platform 1A|Expected 22:11|Expected 23:01|Reported area|Running ·/);
      await shot('history');
      await checkAgain(15,[loko]);
      await expectScreen(['No current report'],/Last known|7 min late|Platform 4|Platform 1A/);
    }
    await openHandoff({denied:true});
    if (gateway) {
      await click(button(/Back to trains/));
      await expectScreen(['Cancelled · NTES','Train 34164'],/Platform [1-9]/);
      await click(page.getByRole('checkbox',{name:'Tomorrow',exact:true}));
      await expectScreen(['Train 34164'],/Cancelled/);
    }
    assert.deepEqual(requests,[]);
    assert.deepEqual(errors,[]);
    console.log('PASS · simulated NTES handoff, clipboard denial, explicit check, delay, forecasts, platforms, source, '+
      (gateway?'gateway priority, refresh, fallback, denial, recovery, mismatch and cancellation':'Loko cache, limited history and expiry'));
  } catch(e) {
    console.error((await page.locator('body').ariaSnapshot()).slice(0,2700),errors,requests);
    await shot('failed');
    throw e;
  } finally {
    await browser.close();
  }
})().catch(e=>{console.error(e);process.exitCode=1;});
