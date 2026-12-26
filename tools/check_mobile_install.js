// Compiled Pages app, isolated Chromium profiles. The browser prompt outcomes
// are simulated. WebAPK installation requires a separate Android check.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const chrome = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');
const target = process.argv[2] || 'http://127.0.0.1:8137/kal-route/';
const out = process.env.IT_SCREENSHOT_DIR;

(async () => {
  const browser = await chromium.launch({executablePath:chrome});
  try {
    for (const [width,height] of [[320,640],[390,844]]) {
      const ctx = await chromium.launchPersistentContext('',{executablePath:chrome,viewport:{width,height},isMobile:true,hasTouch:true,timezoneId:'Asia/Kolkata'});
      const page = await ctx.newPage();
      const errors = [], requests = [];
      page.setDefaultTimeout(14000);
      page.on('pageerror', e => errors.push(e.message));
      page.on('request', r => requests.push(r.url()));
      const shot = async name => {
        if (!out) return;
        fs.mkdirSync(out,{recursive:true});
        await page.screenshot({path:out+'/'+width+'-'+name+'.png'});
      };
      const semantics = async () => {
        await page.locator('flt-semantics-placeholder').first().evaluate(e=>e.click());
        await page.getByRole('button',{name:'Add place'}).waitFor();
      };
      const action = name => page.getByRole('button',{name,exact: typeof name==='string'}).first();
      async function tap(locator) {
        await locator.tap();
        await page.waitForTimeout(450);
      }
      try {
        await page.goto(target);
        const cdp = await ctx.newCDPSession(page);
        await cdp.send('Page.enable');
        const manifest = await cdp.send('Page.getAppManifest');
        assert.equal(manifest.errors.filter(e=>e.critical).length,0);
        const data = JSON.parse(manifest.data);
        assert.equal(new URL(data.start_url,manifest.url).href,target);
        assert.equal(new URL(data.scope,manifest.url).href,target);
        assert.equal(data.display,'standalone');
        assert.ok(data.related_applications.some(app=>app.platform==='webapp' &&
          new URL(app.url,manifest.url).href===manifest.url));
        for (const size of [192,512]) {
          assert.ok(data.icons.some(i=>i.sizes===size+'x'+size));
          assert.ok(data.icons.some(i=>i.sizes===size+'x'+size && i.purpose==='maskable'));
        }
        await page.evaluate(()=>navigator.serviceWorker.ready.then(r=>r.scope));
        const issues = await cdp.send('Page.getInstallabilityErrors');
        assert.deepEqual(issues.installabilityErrors,[]);
        assert.equal(await page.locator('#choices').isVisible(),true);
        assert.equal(await page.locator('a.choice').getAttribute('href'),'https://github.com/abhranilp1998/kal-route/releases/latest');
        assert.equal(requests.some(r=>r.includes('main.dart.js')),false);
        assert.ok(await page.evaluate(()=>document.querySelector('main').scrollWidth<=innerWidth));
        await shot('01-choices');
        for (const outcome of ['dismissed','reject','accepted']) {
          await page.evaluate(outcome=>{
            const event=new Event('beforeinstallprompt',{cancelable:true});
            event.prompt=async()=>{
              window.prompts=(window.prompts||0)+1;
              if(outcome==='reject')throw new Error('simulated browser block');
              return {outcome};
            };
            window.dispatchEvent(event);
          },outcome);
          await tap(page.locator('#install'));
          assert.match(await page.locator('#message').innerText(),
            outcome==='dismissed'?/cancelled/:outcome==='reject'?/could not start/:/requested/);
        }
        assert.equal(await page.evaluate(()=>window.prompts),3);
        await page.evaluate(()=>window.dispatchEvent(new Event('appinstalled')));
        assert.ok(await page.locator('#install').isHidden());
        assert.match(await page.locator('#message').innerText(),/Settings/);
        await page.evaluate(()=>Object.defineProperty(navigator,'getInstalledRelatedApps',{
          configurable:true,value:async()=>[{platform:'webapp',url:'another-app.json'}],
        }));
        await tap(page.locator('#verify'));
        assert.match(await page.locator('#message').innerText(),/unconfirmed/);
        assert.ok(await page.locator('#install').isVisible());
        await page.evaluate(()=>{
          Object.defineProperty(navigator,'getInstalledRelatedApps',{
            configurable:true,value:async()=>[{platform:'webapp',url:'manifest.json'}],
          });
          window.dispatchEvent(new Event('appinstalled'));
        });
        await tap(page.locator('#verify'));
        assert.match(await page.locator('#message').innerText(),/Kal Route is installed/);
        assert.ok(await page.locator('#install').isHidden());
        await tap(page.locator('#browse'));
        await semantics();
        await action('Try a sample trip').waitFor();
        await shot('02-start');
        await tap(action('Try a sample trip'));
        await shot('03-arrival');
        await tap(action('See routes'));
        await shot('04-compare');
        await tap(action('Next route'));
        await tap(action('View journey'));
        assert.match(await page.locator('body').ariaSnapshot(),/8:13/);
        await tap(action('Back'));
        await tap(action('Previous route'));
        await tap(action('View journey'));
        assert.match(await page.locator('body').ariaSnapshot(),/8:28/);
        await shot('05-time');
        await tap(action('Next'));
        await shot('06-tools');
        await tap(action('Plan my trip'));
        await action(/Search or pick on map/).waitFor();
        assert.ok(!requests.some(r=>/gtfs\.zip|loko\.devh|openstreetmap|places\.json/.test(r)));
        assert.equal(await page.evaluate(async()=> (await navigator.permissions.query({name:'geolocation'})).state),'prompt');
        const cached = await page.evaluate(async()=>{
          const keys=await caches.keys();
          return (await (await caches.open(keys.find(k=>k.startsWith('kal-route:')))).keys()).map(r=>r.url);
        });
        for(const file of ['main.dart.js','canvaskit.wasm','sqlite3.wasm','drift_worker.js','index.html']) {
          assert.ok(cached.some(url=>url.endsWith(file)),file);
        }
        assert.ok(cached.every(url=>url.startsWith(target) && !url.includes('?')));
        const bytes = await page.evaluate(async () => {
          const cache = await caches.open((await caches.keys()).find(k=>k.startsWith('kal-route:')));
          const sizes = await Promise.all((await cache.matchAll()).map(async r=>(await r.arrayBuffer()).byteLength));
          return sizes.reduce((sum,n)=>sum+n,0);
        });
        console.log('Shell responses',width,bytes,'uncompressed bytes');
        await ctx.setOffline(true);
        await page.reload();
        await semantics();
        assert.equal(await action('Try a sample trip').count(),0);
        await tap(page.getByRole('tab',{name:'Settings'}));
        await tap(action(/Replay walkthrough/));
        await tap(action('Skip'));
        await tap(action(/Installation options/));
        await page.locator('#choices[open]').waitFor();
        await tap(page.locator('#browse'));
        await page.getByRole('tab',{name:'Settings'}).waitFor();
        assert.deepEqual(errors,[]);
        console.log('PASS',width,'Chrome manifest, installability, prompt handling, guide, permissions, offline reopen, replay, web settings');
      } catch(e) {
        console.error((await page.locator('body').ariaSnapshot()).slice(0,1600),errors);
        await shot('failed');
        throw e;
      } finally {
        await ctx.close();
      }
    }
    // Explicitly emulate the installed display mode. No OS installation here.
    const ctx = await browser.newContext({viewport:{width:360,height:720}});
    const page = await ctx.newPage();
    await page.addInitScript(()=>{
      const original=window.matchMedia.bind(window);
      window.matchMedia=q=>q==='(display-mode: standalone)'?original('(min-width: 1px)'):original(q);
    });
    await page.goto(target);
    await page.locator('flt-semantics-placeholder').first().waitFor({state:'attached'});
    assert.ok(await page.locator('#choices').isHidden());
    await page.evaluate(()=>window.kalRouteOptions());
    assert.ok(await page.locator('#install').isHidden());
    await ctx.close();
    console.log('PASS simulated standalone skips installation and offers no duplicate install');

    const limited = await browser.newContext({viewport:{width:320,height:640},serviceWorkers:'block'});
    const blocked = await limited.newPage();
    const errors = [];
    blocked.on('pageerror', e=>errors.push(e.message));
    await blocked.addInitScript(()=>{
      window.addEventListener('beforeinstallprompt', e=>{
        e.preventDefault();
        e.stopImmediatePropagation();
      },true);
      if (!sessionStorage.getItem('allow')) {
        Object.defineProperty(window,'localStorage',{get(){
          throw new DOMException('Blocked by browser settings','SecurityError');
        }});
      }
    });
    await blocked.goto(target+'?install=1');
    await blocked.locator('#install').click();
    assert.match(await blocked.locator('#message').innerText(),/only offers a shortcut/);
    await blocked.locator('#browse').click();
    await blocked.getByText(/Allow site storage/).waitFor();
    await blocked.evaluate(()=>sessionStorage.setItem('allow','1'));
    await blocked.getByRole('button',{name:'Try again'}).click();
    await blocked.locator('#browse').click();
    await blocked.locator('flt-semantics-placeholder').first().evaluate(e=>e.click());
    await blocked.getByRole('button',{name:'Try a sample trip'}).waitFor();
    assert.deepEqual(errors,[]);
    await limited.close();
    console.log('PASS browser fallback, blocked storage recovery and connected use without a service worker');
  } finally {
    await browser.close();
  }
})().catch(e=>{console.error(e);process.exitCode=1;});
