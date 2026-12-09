// Tests local auth UI with a mocked CAPTCHA provider and mocked Supabase only.
// No real challenges solved, emails sent, accounts created or passwords changed.
const {chromium}=require('playwright'),fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),app=fs.readFileSync(path.join(root,'app.html'),'utf8');
const a=app.indexOf('<div id="mgTestLoginGate"'),gate=app.slice(a,app.indexOf('<div class="layout">',a));
const styles=[...app.matchAll(/<style[^>]*>([\s\S]*?)<\/style>/g)].map(m=>m[1]).join('\n');
const astart=app.indexOf('const MG_USING_PREVIEW_TURNSTILE='),authCode=app.slice(astart,app.indexOf('</script>',astart));
const storageStart=app.indexOf("const MG_AUTH_MODE_KEY="),storage=app.slice(storageStart,app.indexOf('const mgSb=supabase.createClient',storageStart));
const fixture=`<html><head><meta charset="utf-8"><style>${styles}</style><link rel="stylesheet" href="/auth-challenge.css?v=1"><script src="/auth-challenge.js?v=1"></script></head><body>${gate}<script>${storage}\nconst mgSb=window.__authClient;${authCode}\nmgEnsureTestSession();</script></body></html>`;
const server=http.createServer((req,res)=>{const u=new URL(req.url,'http://local');if(u.pathname==='/gate'){res.setHeader('Content-Type','text/html');res.end(fixture);return;}try{const f=path.join(root,u.pathname==='/'?'index.html':u.pathname);res.setHeader('Content-Type',f.endsWith('.js')?'application/javascript':f.endsWith('.css')?'text/css':'text/html');res.end(fs.readFileSync(f));}catch{res.writeHead(404);res.end();}});
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));const base='http://127.0.0.1:'+server.address().port;
 let executablePath=process.env.CHROMIUM_PATH,args=['--no-sandbox'];if(process.env.MG_CHROMIUM_PACKAGE){const c=require(process.env.MG_CHROMIUM_PACKAGE);executablePath=await c.executablePath();args=c.args;}
 const browser=await chromium.launch({executablePath,args,headless:true});
 try{
 const context=await browser.newContext({viewport:{width:360,height:640},serviceWorkers:'block'});
 await context.route('https://**/*',r=>r.abort());await context.route('**/supabase.js',r=>r.fulfill({contentType:'application/javascript',body:'window.supabase={createClient:()=>window.__authClient};'}));
 await context.addInitScript(()=>{
  window.__widgets={};window.__renders=0;window.__removed=[];window.__calls=[];
  window.turnstile={render(target,options){const id='widget-'+(++__renders);__widgets[id]={target:target.id,options};return id;},remove(id){__removed.push(id);delete __widgets[id];}};
  window.__authClient={auth:{getSession:async()=>({data:{session:null}}),onAuthStateChange:()=>{},signInWithPassword:async p=>{__calls.push({type:'login',p});return {data:{session:{user:{id:'test-only'},access_token:'local-only'}}};},resetPasswordForEmail:async(email,p)=>{__calls.push({type:'recovery',email,p});return {error:null};}}};
 });
 const p=await context.newPage();await p.goto(base+'/gate');
 await p.locator('#mgTestLoginEmail').fill('tester@example.invalid');await p.locator('#mgTestLoginPassword').fill('LocalTestOnly!');
 assert(await p.getByRole('button',{name:'Esqueci minha senha',exact:true}).isVisible());
 await p.waitForFunction(()=>__renders===1);await p.locator('#mgTestLoginBtn').click();assert.equal(await p.evaluate(()=>__calls.length),0,'Login bypassed CAPTCHA');
 await p.evaluate(()=>Object.values(__widgets)[0].options['error-callback']());
 await p.getByRole('button',{name:'Tentar verificação novamente',exact:true}).click({timeout:3000});assert.equal(await p.locator('#mgTestLoginEmail').inputValue(),'tester@example.invalid');assert.equal(await p.locator('#mgTestLoginPassword').inputValue(),'LocalTestOnly!');
 assert.equal(await p.evaluate(()=>__renders),2);
 await p.evaluate(()=>Object.values(__widgets)[0].options.callback('mock-token-once'));
 await p.locator('#mgTestLoginRemember').uncheck();await p.locator('#mgTestLoginBtn').click();
 await p.waitForFunction(()=>!document.getElementById('mgTestLoginGate').classList.contains('show'));
 assert.equal(await p.evaluate(()=>__calls[0].p.options.captchaToken),'mock-token-once');assert.equal(await p.evaluate(()=>sessionStorage.getItem('mg-auth-storage-mode')),'session');
 assert.equal(await p.evaluate(()=>Object.keys(__widgets).length),0,'Hidden gate kept challenge running');
 // Direct app recovery opens the existing real recovery UI, preserving email locally.
 await p.goto(base+'/gate');await p.locator('#mgTestLoginEmail').fill('tester@example.invalid');await p.getByRole('button',{name:'Esqueci minha senha',exact:true}).click();
 await p.waitForURL(base+'/?auth=forgot');await p.waitForFunction(()=>document.getElementById('forgotForm').classList.contains('active'));
 assert.equal(await p.locator('#forgotEmail').inputValue(),'tester@example.invalid');assert.equal(await p.evaluate(()=>sessionStorage.getItem('mg-recovery-email')),null);
 await p.waitForFunction(()=>Object.values(__widgets).some(w=>w.target==='turnstileForgot'));
 assert.equal(await p.evaluate(()=>Object.keys(__widgets).length),1,'Hidden login ran another challenge');
 await p.locator('#forgotSendBtn').click();assert.equal(await p.evaluate(()=>__calls.length),0,'Recovery bypassed CAPTCHA');
 await p.evaluate(()=>Object.values(__widgets).find(w=>w.target==='turnstileForgot').options.callback('mock-recovery-token'));
 await p.locator('#forgotSendBtn').click();await p.waitForFunction(()=>__calls.length===1);
 const call=await p.evaluate(()=>__calls[0]);assert.equal(call.type,'recovery');assert.equal(call.p.captchaToken,'mock-recovery-token');assert.equal(call.email,'tester@example.invalid');assert.match(call.p.redirectTo,/\?recovery=1$/);
 await p.evaluate(()=>closeAuth());await p.waitForFunction(()=>Object.keys(__widgets).length===0);
 assert.equal(await p.locator('.mg-auth-challenge-status:visible').count(),0);
 // Landing page starts no challenges while its auth dialog is closed.
 await p.goto(base+'/');await p.waitForTimeout(500);assert.equal(await p.evaluate(()=>__renders),0);
 await p.evaluate(()=>openAuth('login'));await p.waitForFunction(()=>__renders===1);await p.evaluate(()=>closeAuth());await p.waitForFunction(()=>Object.keys(__widgets).length===0);
 // Missing provider stops waiting after 15 seconds and offers explicit retry.
 await p.goto(base+'/gate');await p.evaluate(()=>{mgTestCaptchaController?.dispose();window.turnstile=undefined;const now=Date.now();window.__realNow=Date.now;Date.now=()=>now;mgTestRenderCaptcha();Date.now=()=>now+16000;});
 await p.getByRole('button',{name:'Tentar verificação novamente',exact:true}).waitFor({state:'visible'});
 assert.equal(await p.evaluate(()=>__calls.length),0);
 console.log('PASS: app recovery entry, local email handoff, token-required login/recovery, retry preserves fields, active-only widgets, bounded loader and remember preference');
 }finally{await browser.close();server.close();}
})().catch(e=>{server.close();console.error(e);process.exitCode=1;});
