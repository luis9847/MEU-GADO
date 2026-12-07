// Regression: the real sticky search must never cover the animal form.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const start=source.indexOf('<div class="modal" id="animalModal">');
 const animal=source.slice(start,source.indexOf('<div class="modal"',start+5));
 const lotStart=source.indexOf('<div class="modal" id="lotModal">');
 const lot=source.slice(lotStart,source.indexOf('<div class="modal" id="singleWeightModal">',lotStart));
 const main=source.indexOf('<main class="main">'),header=source.slice(main+19,source.indexOf('</div><div class="content">',main)+6);
 let executablePath=process.env.CHROMIUM_PATH,args=['--no-sandbox','--disable-dev-shm-usage'];
 if(process.env.MG_CHROMIUM_PACKAGE){const c=require(process.env.MG_CHROMIUM_PACKAGE);executablePath=await c.executablePath();args=c.args;}
 const browser=await chromium.launch({executablePath,args,headless:true});
 try{
 const context=await browser.newContext();
 for(const size of [{width:393,height:844},{width:360,height:640},{width:844,height:393},{width:1365,height:950}]){
  const page=await context.newPage();await page.setViewportSize(size);
  await page.setContent('<html class="mg-mobile-device"><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+styles+'</style></head><body><main class="main">'+header+'<div style="height:3000px">Rebanho</div></main>'+animal+lot+'</body></html>');
  await page.addStyleTag({path:path.join(root,'lot-modal.css')});
  await page.evaluate(()=>document.getElementById('animalModal').classList.add('show'));
  // Check the search's actual position: the modal overlay must intercept it.
  assert(await page.locator('#globalSearch').evaluate(input=>{const r=input.getBoundingClientRect(),hit=document.elementFromPoint(r.x+r.width/2,r.y+r.height/2);return !!hit?.closest('#animalModal');}),'Sticky search paints over the animal modal');
  await page.locator('#anum').fill('125');await page.locator('#anum').click();
  assert.equal(await page.locator('#anum').inputValue(),'125');
  assert(await page.locator('#anum').evaluate(el=>{const r=el.getBoundingClientRect();return document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===el;}),'Animal number is covered');
  // Existing quick lot must remain above the animal form after the stack change.
  await page.evaluate(()=>document.getElementById('lotModal').classList.add('show'));
  await page.locator('#lotName').fill('Lote do animal');
  assert(await page.locator('#lotName').evaluate(el=>{const r=el.getBoundingClientRect();return document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===el;}),'Quick lot is behind animal form');
  await page.evaluate(()=>document.getElementById('lotModal').classList.remove('show'));
  assert.equal(await page.locator('#anum').inputValue(),'125');
  await page.evaluate(()=>document.getElementById('animalModal').classList.remove('show'));
  assert(await page.locator('#globalSearch').evaluate(el=>{const r=el.getBoundingClientRect();return document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===el;}),'Search unavailable after closing animal form');
  console.log('PASS: search behind modal, number editable, quick lot above form, search restored',size);await page.close();
 }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
