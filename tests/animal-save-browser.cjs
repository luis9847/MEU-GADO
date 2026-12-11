// Real animal form and save handler; persistence is a local fixture only.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const start=source.indexOf('<div class="modal" id="animalModal">');
 const modal=source.slice(start,source.indexOf('<div class="modal" id="expenseModal">',start));
 const lot=source.slice(source.indexOf('<div class="modal" id="lotModal">'),source.indexOf('<div class="modal" id="singleWeightModal">'));
 const handler=source.slice(source.indexOf('async function saveAnimal(){'),source.indexOf('let weightRowsData='));
 const c=require(process.env.MG_CHROMIUM_PACKAGE),browser=await chromium.launch({executablePath:await c.executablePath(),args:c.args,headless:true});
 try{
 const context=await browser.newContext();
 for(const size of [{width:393,height:844},{width:360,height:640},{width:844,height:393},{width:1365,height:950}]){
  const p=await context.newPage();await p.setViewportSize(size);
  await p.setContent('<html class="mg-mobile-device"><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+styles+'</style></head><body><main style="height:4000px"></main><div class="mg-connection-bar">Conectado</div><nav class="mg-mobile-tabs">Navegação</nav>'+modal+lot+'</body></html>');
  await p.addStyleTag({path:path.join(root,'animal-modal.css')});await p.addStyleTag({path:path.join(root,'lot-modal.css')});
  await p.addStyleTag({content:':root{--mg-animal-safe-top:32px;--mg-animal-safe-bottom:24px}'});
  await p.addScriptTag({content:`let editingAnimalId=null,pendingAnimalPhoto='';window.saved=[];window.failSave=false;window.alerts=[];
   window.alert=message=>alerts.push(message);function mgReadBreedingForm(){return {}};const MGBirthChecklist={read:()=>({})};
   function mgAnimalName(s){return s||''}function appendAnimalMetaToNotes(s){return s}function invalidatePerformanceCache(){}
   function closeModal(id){document.getElementById(id).classList.remove('show')}
   async function loadAnimals(){}async function dashboard(){}async function loadLots(){}async function loadExpenses(){}async function loadWeightHistory(){}
   async function api(url,opt){if(failSave)throw Error('Falha simulada');saved.push({url,...opt});}
   ${handler}`});
  await p.addScriptTag({path:path.join(root,'animal-modal.js')});await p.addScriptTag({path:path.join(root,'lot-modal.js')});
  await p.evaluate(()=>{scrollTo(0,450);document.getElementById('animalModal').classList.add('show')});
  await p.waitForFunction(()=>document.body.classList.contains('mg-animal-modal-open'));
  const save=p.locator('#animalSaveBtn');
  async function visible(height){const b=await save.boundingBox();assert(b&&b.y>=32&&b.y+b.height<=height-24,'Save overlaps system bars');assert(await save.evaluate(el=>{const r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));}),'Save covered');}
  await visible(size.height);await save.click();assert.equal(await p.evaluate(()=>saved.length),0);
  await p.locator('#anum').fill('QA123');await p.locator('#aweight').fill('380');
  await p.locator('.animal-modal-fields').evaluate(el=>el.scrollTop=el.scrollHeight);await visible(size.height);assert.equal(await p.evaluate(()=>scrollY),0);
  await p.setViewportSize({width:size.width,height:340});await p.waitForFunction(()=>parseFloat(animalModal.style.getPropertyValue('--mg-animal-viewport-height'))<=340);await visible(340);
  await p.evaluate(()=>failSave=true);await save.click();assert.equal(await p.locator('#anum').inputValue(),'QA123');await visible(340);
  // Quick lot remains above the animal form and restores its scroll lock.
  await p.evaluate(()=>lotModal.classList.add('show'));await p.waitForFunction(()=>document.body.classList.contains('mg-lot-modal-open'));
  assert(await p.locator('#lotName').evaluate(el=>{const r=el.getBoundingClientRect();return el===document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)}));
  await p.evaluate(()=>lotModal.classList.remove('show'));await p.waitForFunction(()=>!document.body.classList.contains('mg-lot-modal-open'));await visible(340);
  await p.evaluate(()=>failSave=false);await save.click();await p.waitForFunction(()=>!document.body.classList.contains('mg-animal-modal-open'));
  const saved=await p.evaluate(()=>saved);assert.equal(saved.length,1);assert.equal(saved[0].method,'POST');assert.equal(JSON.parse(saved[0].body).number,'QA123');assert.equal(JSON.parse(saved[0].body).entry_weight,380);assert(await p.evaluate(()=>scrollY>0));
  await p.setViewportSize(size);await p.evaluate(()=>{editingAnimalId=99;animalSaveBtn.textContent='Salvar alterações';animalModal.classList.add('show')});await p.waitForFunction(()=>document.body.classList.contains('mg-animal-modal-open'));await visible(size.height);await save.click();await p.waitForFunction(()=>saved.length===2);assert.equal(await p.evaluate(()=>saved[1].url),'/api/animals/99');assert.equal(await p.evaluate(()=>saved[1].method),'PUT');
  console.log('PASS visible save, system insets, keyboard resize, validation, failure/retry, create/edit, quick lot:',size);await p.close();
 }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
