// Run from the repository root. Uses only the offline research page.
const {chromium} = require('playwright-core');
const {pathToFileURL} = require('node:url');
const path = require('node:path');
const fs = require('node:fs');
const assert = require('node:assert/strict');

const folder = path.resolve(__dirname, '../research/kolkata');
const executablePath = process.env.CHROME_PATH || (process.platform === 'darwin'
  ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' : '/usr/bin/google-chrome');
const output = process.env.GUIDE_OUTPUT;
if (output) fs.mkdirSync(output,{recursive:true});

async function check(browser, width) {
  const mobile = width <= 690;
  const page = await browser.newPage({viewport:{width,height:mobile?844:1000}});
  // Keep clipboard tests inside the isolated page.
  await page.addInitScript(()=>{
    Object.defineProperty(navigator,'clipboard',{value:{writeText:async value=>{window.copied=value;}}});
  });
  page.setDefaultTimeout(5000);
  const errors=[];
  page.on('pageerror', error=>errors.push(error.message));
  page.on('request', request=>{if (/^https?:/.test(request.url())) errors.push(request.url());});
  const id = value=>page.locator('#'+value);
  const panel = name=>page.locator('[data-panel="'+name+'"]').click();
  async function fits(){
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth <= window.innerWidth), 'Overflow at '+width);
  }
  async function shot(name){
    if (output) await page.screenshot({path:path.join(output,name+'-'+width+'.png')});
  }
  async function exportRows(count){
    const [file] = await Promise.all([page.waitForEvent('download'),id('csv').click()]);
    const csv=fs.readFileSync(await file.path(),'utf8');
    assert.equal(csv.trim().split(/\r?\n/).length,count+1);
    if (count===40 && output) fs.writeFileSync(path.join(output,'providers.csv'),csv);
  }
  await page.goto(pathToFileURL(path.join(folder,'index.html')).href);
  assert.equal(await page.locator('.entry').count(),40);
  await fits();
  await shot('directory');
  if(width===1280){
    await exportRows(40);
    const data=await page.evaluate(()=>JSON.parse(document.getElementById('providers').textContent));
    assert.equal(new Set(data.map(r=>r[0])).size,40);
    for(const [i,row] of data.entries()){
      assert.equal(row.length,11);
      await page.locator('.entry').nth(i).click();
      assert.equal(await id('activeSource').innerText(),row[0]);
      assert.equal(await page.locator('#detail a').count(),Object.keys(row[10]).length);
      assert.ok(Object.values(row[10]).every(url=>new URL(url).protocol==='https:'));
      if(row[9]){
        const draft=await id('letter').inputValue();
        assert.match(draft,/Kal Route/);
        assert.doesNotMatch(draft,/undefined/);
      }
    }
  }
  await id('mode').selectOption('Bus');
  await id('access').selectOption('Official');
  await id('search').fill('VS-2');
  assert.equal(await page.locator('.entry').count(),1);
  await exportRows(1);
  await page.locator('.entry').click();
  assert.ok(await id('activeSource').isVisible());
  await page.locator('summary').click();
  assert.match(await id('letter').inputValue(),/AC-39/);
  await id('letter').fill('Temporary edit');
  await id('copy').click();
  assert.equal(await page.evaluate(()=>window.copied),'Temporary edit');
  assert.match(await id('notice').innerText(),/Copied/);
  await fits();
  if(mobile)await id('back').click();
  await id('search').fill('nothing-matches-this-000');
  assert.ok(await id('csv').isDisabled());
  await id('reset').click();
  await page.locator('.entry').nth(1).click();
  assert.equal(await id('letter').inputValue(),'Temporary edit');
  if(mobile)await id('back').click();
  await panel('pilot');
  await fits();
  await page.locator('[data-go]').first().getByText('Loko').click();
  assert.equal(await id('activeSource').innerText(),'Loko');
  await fits();
  if(mobile)await id('back').click();
  await panel('cost');
  assert.match(await id('estimate').innerText(),/28,800/);
  assert.match(await id('planName').innerText(),/Starter/);
  await page.locator('[data-case]').last().click();
  assert.match(await id('estimate').innerText(),/1,72,800/);
  assert.match(await id('planName').innerText(),/Scale/);
  await id('seconds').fill('0');
  assert.match(await id('estimate').innerText(),/Check the values/);
  await page.locator('[data-case]').first().click();
  await fits();
  await panel('stations');
  assert.equal(await page.locator('#matches tr').count(),355);
  await id('stationSearch').fill('sdah');
  assert.match(await id('matches').innerText(),/rail_sealdah/);
  await id('stationSearch').fill('rail_shalimar');
  assert.match(await id('matches').innerText(),/SHM/);
  await id('clearStation').click();
  await fits();
  assert.deepEqual(errors,[]);
  await page.close();
  console.log('Passed offline guide at '+width+'px');
}
(async()=>{
  const browser=await chromium.launch({executablePath});
  try{
    for(const width of [1280,768,390,320])await check(browser,width);
  }finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
