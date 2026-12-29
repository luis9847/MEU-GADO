const {chromium}=require('playwright'),fs=require('fs'),path=require('path'),http=require('http'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
(async()=>{
 const server=http.createServer((req,res)=>{const pathname=new URL(req.url,'http://local').pathname;const file=path.join(root,pathname);try{res.setHeader('Content-Type',file.endsWith('.js')?'application/javascript':file.endsWith('.css')?'text/css':'text/html');let data=fs.readFileSync(file);if(pathname==='/app.html')data=data.toString().replace('load().catch(err=>{','Promise.resolve().catch(err=>{');res.end(data);}catch{res.statusCode=404;res.end();}}).listen(0,'127.0.0.1');
 await new Promise(resolve=>server.listening?resolve():server.on('listening',resolve));
 const c=require(process.env.MG_CHROMIUM_PACKAGE),browser=await chromium.launch({executablePath:await c.executablePath(),args:c.args,headless:true});
 try{
  const p=await browser.newPage({serviceWorkers:'block',viewport:{width:390,height:844}}),errors=[];
  p.on('pageerror',e=>errors.push(e.message));p.on('dialog',d=>d.accept());await p.route('https://**/*',r=>r.abort());
  await p.goto('http://127.0.0.1:'+server.address().port+'/app.html');
  await p.evaluate(()=>{
   mgUser={id:'fixture-a'};mgFarm={id:100,name:'Fixture'};mgFarmRole='owner';mgPlanState={can_write:true,status:'trial',features:{core:true}};
   document.getElementById('mgTestLoginGate')?.remove();document.documentElement.classList.remove('mg-route-boot');
   window.fixture={animals:[],lots:[],weights:[]};
   api=async(url)=>url==='/api/animals'?fixture.animals:url==='/api/lots'?fixture.lots:url==='/api/weighings/recent'?fixture.weights:[];
   renderReadyAnimalsForSale=()=>{};
  });
  assert.equal(await p.locator('#firstSteps').isVisible(),false);
  await p.evaluate(async()=>{await loadAnimals();await loadLots();show('inicio');});
  assert.equal(await p.locator('#firstSteps').isVisible(),true);
  assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'1');
  assert.equal(await p.locator('[data-guide-action="weight"]').isEnabled(),false);
  await p.locator('[data-guide-action="lot"]').click();assert.equal(await p.locator('#lotModal.show').count(),1);await p.evaluate(()=>closeModal('lotModal'));
  await p.evaluate(async()=>{fixture.lots=[{id:1,name:'Lote QA',active:true}];await loadLots();});
  assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'2');
  await p.locator('[data-guide-action="animal"]').click();assert.equal(await p.locator('#animalModal.show').count(),1);await p.evaluate(()=>closeModal('animalModal'));
  await p.evaluate(async()=>{fixture.animals=[{id:2,number:'QA',category:'Boi',status:'active'}];await loadAnimals();});
  assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'3');
  await p.locator('[data-guide-action="weight"]').click();assert.equal(await p.locator('#pesagem.active').count(),1);
  await p.evaluate(()=>show('inicio'));
  await p.getByRole('button',{name:'Minimizar guia'}).click();await p.evaluate(()=>mgFirstSteps.refresh());assert.equal(await p.locator('#mgStepsProgress').count(),0);
  await p.getByRole('button',{name:'Abrir guia'}).click();assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'3');
  await p.evaluate(async()=>{fixture.weights=[{id:3,animal_id:2,weighing_date:'2026-12-29',weight:392}];await loadRecentWeighings();});assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'4');
  await p.getByRole('button',{name:'Minimizar guia'}).click();
  // A new farm starts with fresh progress and preferences, and pending rows do not count as sent.
  await p.evaluate(async()=>{mgFarm={id:101,name:'Outra'};fixture={animals:[],lots:[],weights:[]};await loadAnimals();await loadLots();});assert.equal(await p.locator('#mgStepsProgress').getAttribute('value'),'1');
  for(const width of [320,390,844,1365]){await p.setViewportSize({width,height:844});const bounds=await p.locator('#firstSteps').evaluate(e=>({client:e.clientWidth,scroll:e.scrollWidth}));assert(bounds.scroll<=bounds.client+1);console.log('PASS guide layout',width);}
  await p.setViewportSize({width:390,height:844});await p.locator('#firstSteps').screenshot({path:'/tmp/meu-gado-first-steps.png'});
  await p.evaluate(()=>{mgFarmRole='employee';mgFirstSteps.refresh();});assert.equal(await p.locator('#firstSteps').isVisible(),false);
  await p.evaluate(()=>{mgFarmRole='owner';mgPlanState.can_write=false;mgFirstSteps.refresh();});assert.equal(await p.locator('#firstSteps').isVisible(),false);
  await p.evaluate(()=>{
   MGDiagnostics.record('api','/api/animals/999?email=secret@example.invalid','POST',Error('Senha=secret@example.invalid token=abc'));
   for(let i=0;i<30;i++)MGDiagnostics.record('api','/api/weighings','POST',Error('network failed'));
  });
  const report=await p.evaluate(()=>MGDiagnostics.report());assert(!report.includes('secret')&&!report.includes('999'));assert.equal(JSON.parse(report).events.length,20);
  await p.evaluate(()=>{mgFarm={id:102};});assert.equal(JSON.parse(await p.evaluate(()=>MGDiagnostics.report())).events.length,0);
  await p.evaluate(()=>show('ajuda'));await p.getByText('Diagnóstico para o suporte',{exact:true}).click();await p.getByRole('button',{name:'Copiar diagnóstico'}).click();assert.equal(await p.locator('#mgDiagnosticText').isVisible(),true);
  assert.deepEqual(errors,[]);console.log('PASS real loaders, actions, progress, dismissal, farm isolation, roles, diagnostic redaction and limit');
 }finally{await browser.close();server.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
