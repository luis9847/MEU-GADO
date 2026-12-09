// Real drawer styles with simulated system insets; this is not a physical-device test.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const side=source.slice(source.indexOf('<aside class="side">'),source.indexOf('</aside>')+8);
 const c=require(process.env.MG_CHROMIUM_PACKAGE),browser=await chromium.launch({executablePath:await c.executablePath(),args:c.args,headless:true});
 try{
  const context=await browser.newContext();
  for(const mode of [{width:393,height:844,mobile:true,top:32,bottom:24,left:0},{width:844,height:393,mobile:true,top:0,bottom:24,left:32},{width:360,height:640,mobile:false,top:24,bottom:24,left:0},{width:393,height:844,mobile:true,top:0,bottom:0,left:0},{width:1365,height:950,mobile:false,top:0,bottom:0,left:0}]){
   const page=await context.newPage();await page.setViewportSize({width:mode.width,height:mode.height});
   await page.setContent(`<html class="${mode.mobile?'mg-mobile-device':''}"><head><style>${styles}</style></head><body class="mg-mobile-nav-open"><div class="layout">${side}<div class="mobile-nav-backdrop" onclick="document.body.classList.remove('mg-mobile-nav-open')"></div><main>Rebanho</main></div></body></html>`);
   const baseline=await page.locator('.side').boundingBox();
   await page.addStyleTag({path:path.join(root,'navigation-safe-area.css')});
   await page.addStyleTag({content:`:root{--mg-nav-safe-top:${mode.top}px;--mg-nav-safe-bottom:${mode.bottom}px;--mg-nav-safe-left:${mode.left}px}.side{transition:none!important}`});
   await page.locator('.side').evaluate(el=>el.style.setProperty('transition','none','important'));
   if(mode.mobile||mode.width<=760){
    const box=await page.locator('.side').boundingBox();assert.equal(box.y,mode.top);assert(Math.abs(box.height-(mode.height-mode.top-mode.bottom))<1);
    const brand=await page.locator('.brand').boundingBox();assert(brand.y>=mode.top);assert(brand.x>=mode.left);
    await page.locator('.side').evaluate(el=>el.scrollTop=el.scrollHeight);
    const exit=page.locator('.side-link').last(),r=await exit.boundingBox();assert(r.y>=mode.top);assert(r.y+r.height<=mode.height-mode.bottom);
    assert(await exit.evaluate(el=>{const r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));}));
    await page.mouse.click(mode.width-10,mode.top+50);
    assert(!(await page.locator('body').getAttribute('class')).includes('mg-mobile-nav-open'));
    const closed=await page.locator('.side').boundingBox();assert(closed.x+closed.width<=0);
   }else{assert.deepEqual(await page.locator('.side').boundingBox(),baseline);}
   console.log('PASS drawer insets, scroll, close:',JSON.stringify(mode));await page.close();
  }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
