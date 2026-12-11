// Actual health form and save handler, with local persistence instead of live API.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const start=source.indexOf('<div class="modal" id="healthModal">');
 const modal=source.slice(start,source.indexOf('<div class="modal" id="healthApplicationModal">',start));
 const handler=source.slice(source.indexOf('async function saveHealth(){'),source.indexOf('async function deleteHealth('));
 const c=require(process.env.MG_CHROMIUM_PACKAGE),browser=await chromium.launch({executablePath:await c.executablePath(),args:c.args,headless:true});
 try{
 const context=await browser.newContext();
 for(const size of [{width:393,height:844},{width:360,height:640},{width:844,height:393},{width:1365,height:950}]){
  const p=await context.newPage();await p.setViewportSize(size);
  await p.setContent('<html class="mg-mobile-device"><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+styles+'</style></head><body><main style="height:4000px"></main><div class="mg-connection-bar">Conectado</div><nav class="mg-mobile-tabs">Navegação</nav>'+modal+'</body></html>');
  await p.addStyleTag({path:path.join(root,'health-modal.css')});
  await p.addStyleTag({content:':root{--mg-health-safe-top:32px;--mg-health-safe-bottom:24px}'});
  await p.addScriptTag({content:`let healthEditId=null;window.saved=[];window.failSave=false;window.alerts=[];
   window.alert=message=>alerts.push(message);function closeModal(id){document.getElementById(id).classList.remove('show')}
   async function loadHealth(){}async function dashboard(){}function updateHealthProductLibrary(){}
   async function api(url,opt){if(failSave)throw Error('Falha simulada');saved.push({url,...opt});}
   ${handler}`});
  await p.addScriptTag({path:path.join(root,'health-modal.js')});
  await p.evaluate(()=>{scrollTo(0,450);healthModal.classList.add('show')});
  await p.waitForFunction(()=>document.body.classList.contains('mg-health-modal-open'));
  const save=p.locator('#healthSaveBtn');assert.equal(await save.count(),1);
  async function visible(height){const b=await save.boundingBox();assert(b&&b.y>=32&&b.y+b.height<=height-24,'Save overlaps system bars');assert(await save.evaluate(el=>{const r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));}),'Save covered');}
  await visible(size.height);await save.click();assert.equal(await p.evaluate(()=>saved.length),0,'Missing date must not save');
  await p.locator('#hdate').fill('2026-12-11');await p.locator('#hlot').fill('Lote QA');await p.locator('#hnotes').fill('Registro de teste');
  await p.evaluate(()=>{hproduct.value='Produto de teste';htype.value='Medicamento';hanimal.add(new Option('Animal QA','42'));hanimal.value='42'});
  await p.locator('.health-modal-fields').evaluate(el=>el.scrollTop=el.scrollHeight);await visible(size.height);assert.equal(await p.evaluate(()=>scrollY),0);
  await p.setViewportSize({width:size.width,height:340});await p.waitForFunction(()=>parseFloat(healthModal.style.getPropertyValue('--mg-health-viewport-height'))<=340);await visible(340);
  await p.evaluate(()=>failSave=true);await save.click();assert.equal(await p.locator('#hnotes').inputValue(),'Registro de teste');await visible(340);
  await p.evaluate(()=>failSave=false);await save.click();await p.waitForFunction(()=>!document.body.classList.contains('mg-health-modal-open'));
  const saved=await p.evaluate(()=>saved);assert.equal(saved.length,1);assert.equal(saved[0].method,'POST');assert.equal(saved[0].url,'/api/health');assert.deepEqual(JSON.parse(saved[0].body),{event_type:'Medicamento',product:'Produto de teste',event_date:'2026-12-11',next_due_date:null,animal_id:42,lot:'Lote QA',notes:'Registro de teste'});assert(await p.evaluate(()=>scrollY>0));
  await p.setViewportSize(size);await p.evaluate(()=>{healthEditId=99;healthSaveBtn.textContent='Salvar alterações';healthModal.classList.add('show')});await p.waitForFunction(()=>document.body.classList.contains('mg-health-modal-open'));await visible(size.height);await save.click();await p.waitForFunction(()=>saved.length===2);assert.equal(await p.evaluate(()=>saved[1].url),'/api/health/99');assert.equal(await p.evaluate(()=>saved[1].method),'PUT');
  console.log('PASS health save: visible footer, system insets, keyboard resize, validation, failure/retry, POST/PUT',size);await p.close();
 }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
