// Actual profile weight-table template and styles; no live records are changed.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8'),styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const start=source.indexOf('<div class="ap8-card ap8-wide ap8-weight-history">'),end=source.indexOf('<div class="ap8-card">',start+10),template=source.slice(start,end);
 const render=new Function('a','ws','weightEvolutionHtml','ap8Date','ap8Esc','return `'+template+'`');
 const ws=[{weighing_date:'2026-12-15',weight:392,notes:'Pesagem posterior de teste'},{weighing_date:'2026-12-07',weight:380,notes:'Peso inicial'}];
 const c=require(process.env.MG_CHROMIUM_PACKAGE),browser=await chromium.launch({executablePath:await c.executablePath(),args:c.args,headless:true});
 try{const context=await browser.newContext();for(const size of [{width:360,height:640},{width:393,height:844},{width:844,height:393},{width:1365,height:950}]){
  const p=await context.newPage();await p.setViewportSize(size);const mobile=size.width<1000;
  const content=render({},ws,()=>'<div style="height:350px">Gráfico</div>',x=>x,x=>x);
  await p.setContent('<html class="'+(mobile?'mg-mobile-device':'')+'"><head><style>'+styles+'</style></head><body><div id="animalProfileModal" class="modal show"><div class="modalbox" style="width:min(1180px,97vw)"><div class="head">Ficha do animal</div><div class="ap8-grid">'+content+'<div style="height:800px">Outros registros</div></div></div></div></body></html>');
  await p.addStyleTag({path:path.join(root,'weight-history.css')});
  const region=p.locator('.ap8-weight-scroll');assert.equal(await region.locator('th').allTextContents().then(a=>a.join(',')),'Data,Peso,Variação,Observação');assert.match(await region.innerText(),/\+12.0 kg/);assert.match(await region.innerText(),/380.0 kg/);assert.match(await region.innerText(),/392.0 kg/);
  const outer=await p.locator('#animalProfileModal>.modalbox').evaluate(el=>({client:el.clientWidth,scroll:el.scrollWidth}));assert(outer.scroll<=outer.client+2,'Profile has horizontal overflow');
  await region.scrollIntoViewIfNeeded();await region.evaluate(el=>el.scrollLeft=el.scrollWidth);
  assert(await region.locator('tbody tr:first-child td:last-child').evaluate(td=>{const r=td.getBoundingClientRect(),s=td.closest('.ap8-weight-scroll').getBoundingClientRect();return r.right<=s.right+1&&r.left>=s.left-1}),'Right-hand column remains cut off');
  await region.evaluate(el=>el.scrollLeft=0);if(size.width<620)assert(await region.evaluate(el=>el.scrollWidth>el.clientWidth),'Expected scrollable table on mobile');
  assert.equal(await region.getAttribute('tabindex'),'0');await region.focus();await p.keyboard.press('End');
  assert.equal((await region.locator('tbody tr').count()),2);assert(!await p.locator('.ap8-empty').count());
  console.log('PASS weights, 12kg gain, bounded profile, reachable last column',size);await p.close();
 }}finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
