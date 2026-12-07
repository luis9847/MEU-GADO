// Uses the actual modal markup, cascade, open/edit/save handlers and viewport helper.
// All persistence is a local fixture; never connects to customer accounts.
const {chromium}=require('playwright');
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const modal=source.slice(source.indexOf('<div class="modal" id="lotModal">'),source.indexOf('<div class="modal" id="singleWeightModal">'));
 const lotHandlers=source.slice(source.indexOf('function openLot(){'),source.indexOf('async function deleteLot('));
 let executablePath=process.env.CHROMIUM_PATH,args=['--no-sandbox','--disable-dev-shm-usage'];
 if(process.env.MG_CHROMIUM_PACKAGE){const c=require(process.env.MG_CHROMIUM_PACKAGE);executablePath=await c.executablePath();args=c.args;}
 const browser=await chromium.launch({executablePath,args,headless:true});
 try{
 const context=await browser.newContext();
 for(const size of [{width:393,height:844},{width:393,height:360},{width:844,height:393},{width:1365,height:950}]){
  const p=await context.newPage();await p.setViewportSize(size);
  await p.setContent('<!doctype html><html class="mg-mobile-device"><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+styles+'</style></head><body><main style="height:4000px;padding-top:500px"><button id="openFixture" onclick="openLot()">Criar um lote</button><div id="animalModal" class="modal"><select id="alot"></select></div></main><nav class="mg-mobile-tabs"><button>Início</button><button>Animais</button><button>Finanças</button><button>Mais</button></nav>'+modal+'</body></html>');
  await p.addStyleTag({path:path.join(root,'lot-modal.css')});
  await p.addScriptTag({content:`let quickLotForAnimal=false,editingLotId=null,lotsData=[];
   window.saved=[];window.loads=0;
   async function api(url,opt){window.saved.push({url,...opt});}
   async function loadLots(){window.loads++;if(quickLotForAnimal)alot.add(new Option(lotName.value,lotName.value));}
   async function loadAnimals(){}
   function mgHasPlanFeature(){return true;}function mgPlanExplain(){}
   function updateReproPrediction(){}
   function openModal(id){document.getElementById(id).classList.add('show');}
   function closeModal(id){document.getElementById(id).classList.remove('show');}
   ${lotHandlers}`});
  await p.addScriptTag({path:path.join(root,'lot-modal.js')});
  await p.evaluate(()=>window.scrollTo(0,450));
  await p.locator('#openFixture').click();
  await p.waitForFunction(()=>document.body.classList.contains('mg-lot-modal-open'));
  await p.locator('#lotName').fill('Lote teste');
  await p.locator('#lotNotes').fill('Observação de teste');
  const save=p.locator('#lotSaveBtn'),bounds=await save.boundingBox();
  assert(bounds&&bounds.y>=0&&bounds.y+bounds.height<=size.height,'Save is outside viewport');
  assert(await save.evaluate(el=>{const r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));}),'Save is covered');
  if(size.width<760)assert.equal(await p.locator('.mg-mobile-tabs').evaluate(el=>getComputedStyle(el).visibility),'hidden');
  assert.equal(await p.locator('body').evaluate(el=>getComputedStyle(el).position),'fixed');
  const fields=p.locator('.lot-modal-fields');await fields.hover();await p.mouse.wheel(0,500);
  assert.equal(await p.evaluate(()=>scrollY),0,'Background moved behind modal');
  await save.click();await p.waitForFunction(()=>!document.body.classList.contains('mg-lot-modal-open'));
  const saved=await p.evaluate(()=>saved);
  assert.equal(saved.length,1);assert.equal(saved[0].method,'POST');assert.deepEqual(JSON.parse(saved[0].body),{name:'Lote teste',notes:'Observação de teste',active:true});
  assert.notEqual(await p.locator('body').evaluate(el=>getComputedStyle(el).position),'fixed');
  assert((await p.evaluate(()=>scrollY))>0,'Background scroll position not restored');
  // Opening from an animal form preserves that form and selects the new lot.
  await p.evaluate(()=>{document.getElementById('animalModal').classList.add('show');openQuickLot();});
  await p.locator('#lotName').fill('Lote do animal');await save.click();
  await p.waitForFunction(()=>!document.body.classList.contains('mg-lot-modal-open'));
  assert.equal(await p.locator('#animalModal').getAttribute('class'),'modal show');assert.equal(await p.locator('#alot').inputValue(),'Lote do animal');
  await p.evaluate(()=>{document.getElementById('animalModal').classList.remove('show');lotsData=[{id:9,name:'Lote existente',notes:'',active:true}];editLot(9);});
  await p.locator('#lotName').fill('Lote editado');await save.click();
  await p.waitForFunction(()=>!document.body.classList.contains('mg-lot-modal-open'));
  assert.equal(await p.evaluate(()=>saved.at(-1).method),'PUT');
  await p.evaluate(()=>openLot());await p.waitForFunction(()=>document.body.classList.contains('mg-lot-modal-open'));
  // A shorter visual viewport models the keyboard shrinking the usable screen.
  await p.setViewportSize({width:size.width,height:300});
  await p.waitForFunction(()=>parseFloat(document.getElementById('lotModal').style.getPropertyValue('--mg-lot-viewport-height'))<=300);
  const small=await save.boundingBox();assert(small.y>=0&&small.y+small.height<=300,'Save hidden after keyboard/resize');
  await p.getByRole('button',{name:'Fechar',exact:true}).click();
  await p.waitForFunction(()=>!document.body.classList.contains('mg-lot-modal-open'));
  console.log('PASS lot create/edit/quick-create, hit target, background lock and keyboard viewport',size);
  await p.close();
 }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
