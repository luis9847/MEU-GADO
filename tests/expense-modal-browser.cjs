// Real expense markup/styles and save/edit handlers, with local-only persistence.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const source=fs.readFileSync(path.join(root,'app.html'),'utf8');
 const styles=[...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
 const start=source.indexOf('<div class="modal" id="expenseModal">');
 const modal=source.slice(start,source.indexOf('<div class="modal" id="healthModal">',start));
 const handlers=source.slice(source.indexOf('function mgExpenseLotOptions('),source.indexOf('let healthData=[]'));
 let executablePath=process.env.CHROMIUM_PATH,args=['--no-sandbox','--disable-dev-shm-usage'];
 if(process.env.MG_CHROMIUM_PACKAGE){const c=require(process.env.MG_CHROMIUM_PACKAGE);executablePath=await c.executablePath();args=c.args;}
 const browser=await chromium.launch({executablePath,args,headless:true});
 try{
 const context=await browser.newContext();
 for(const size of [{width:393,height:844},{width:360,height:640},{width:844,height:393},{width:1365,height:950}]){
  const p=await context.newPage();await p.setViewportSize(size);
  await p.setContent('<html class="mg-mobile-device"><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>'+styles+'</style></head><body><main style="height:4000px;padding-top:500px"><button id="openExpense" onclick="openNewExpense()">Novo gasto</button></main><div class="mg-connection-bar">Conectado</div><nav class="mg-mobile-tabs"><button>Início</button><button>Animais</button><button>Finanças</button><button>Mais</button></nav>'+modal+'</body></html>');
  await p.addStyleTag({path:path.join(root,'expense-modal.css')});
  await p.addScriptTag({content:`let editingExpenseId=null,lotsData=[{name:'Lote teste',active:true}];
   window.saved=[];window.failSave=false;window.alerts=[];window.loads=0;
   window.alert=message=>alerts.push(message);
   function mgNormalizeLabel(s){return String(s).toLowerCase();}
   function openModal(id){document.getElementById(id).classList.add('show');}
   function closeModal(id){document.getElementById(id).classList.remove('show');}
   async function loadExpenses(){loads++;}async function dashboard(){}
   async function api(url,opt){if(!opt)return [{id:99,category:'Frete',amount:75,expense_date:'2026-12-08',description:'Frete antigo',lot:'Lote teste',notes:'Editar'}];if(failSave)throw Error('Falha simulada');saved.push({url,...opt});}
   ${handlers}`});
  await p.addScriptTag({path:path.join(root,'expense-modal.js')});
  await p.evaluate(()=>scrollTo(0,450));await p.locator('#openExpense').click();
  await p.waitForFunction(()=>document.body.classList.contains('mg-expense-modal-open'));
  const save=p.locator('#expenseSaveBtn');
  async function assertSave(height){const b=await save.boundingBox();assert(b&&b.y>=0&&b.y+b.height<=height,'Save outside visible viewport');assert(await save.evaluate(el=>{const r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));}),'Save covered by another element');}
  await assertSave(size.height);
  await save.click();assert.equal(await p.evaluate(()=>saved.length),0,'Incomplete expense saved');
  await p.locator('#ecat').selectOption('Frete');await p.locator('#eamount').fill('125.50');
  await p.locator('#eexpenseLot').selectOption('Lote teste');await p.locator('#edescription').fill('Transporte do lote');await p.locator('#enotes').fill('Observação de teste');
  await assertSave(size.height);
  await p.locator('.expense-modal-fields').hover();await p.mouse.wheel(0,1000);assert.equal(await p.evaluate(()=>scrollY),0,'Background scroll escaped');
  await p.setViewportSize({width:size.width,height:300});
  await p.waitForFunction(()=>parseFloat(document.getElementById('expenseModal').style.getPropertyValue('--mg-expense-viewport-height'))<=300);
  await assertSave(300);
  // Failed persistence must preserve entries and leave save accessible for retry.
  await p.evaluate(()=>failSave=true);await save.click();assert.equal(await p.locator('#edescription').inputValue(),'Transporte do lote');assert(await p.locator('#expenseModal').isVisible());await assertSave(300);
  await p.evaluate(()=>failSave=false);await save.click();await p.waitForFunction(()=>!document.body.classList.contains('mg-expense-modal-open'));
  const saved=await p.evaluate(()=>saved);assert.equal(saved.length,1);assert.equal(saved[0].url,'/api/expenses');assert.equal(saved[0].method,'POST');
  const data=JSON.parse(saved[0].body);assert.equal(data.amount,125.5);assert.equal(data.category,'Frete');assert.equal(data.lot,'Lote teste');assert.equal(data.description,'Transporte do lote');assert.equal(data.notes,'Observação de teste');assert.match(data.expense_date,/^\d{4}-\d{2}-\d{2}$/);
  assert(await p.evaluate(()=>scrollY>0),'Scroll position lost');
  await p.setViewportSize(size);await p.evaluate(()=>editExpense(99));
  await p.waitForFunction(()=>document.body.classList.contains('mg-expense-modal-open'));
  assert.equal(await p.locator('#expenseSaveBtn').innerText(),'Salvar alterações');await p.locator('#eamount').fill('90');await save.click();
  await p.waitForFunction(()=>!document.body.classList.contains('mg-expense-modal-open'));
  assert.equal(await p.evaluate(()=>saved.at(-1).url),'/api/expenses/99');assert.equal(await p.evaluate(()=>saved.at(-1).method),'PUT');
  assert.equal(await p.evaluate(()=>JSON.parse(saved.at(-1).body).amount),90);
  console.log('PASS: visible save, keyboard viewport, fields scroll, validation, failed save/retry, create and edit',size);await p.close();
 }
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
