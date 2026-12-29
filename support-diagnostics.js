(function(){
 'use strict';
 const LIMIT=20,BUILD='primeiros-passos-v58';
 function scope(){const s=window.mgFirstStepsRead?.();return s?.userId&&s?.farmId?'mg-diagnostics-v1:'+s.userId+':'+s.farmId:null;}
 function read(){try{const k=scope(),rows=k?JSON.parse(sessionStorage.getItem(k)||'[]'):[];return Array.isArray(rows)?rows.filter(r=>r&&typeof r==='object').slice(-LIMIT):[];}catch(_){return [];}}
 function category(error){const msg=String(error?.message||'');return !navigator.onLine?'offline':/fetch|network|connection/i.test(msg)?'conexao':/permission|permiss|42501|acesso/i.test(msg)?'acesso':'operacao';}
 function area(path){const match=String(path).match(/^\/api\/(animals|lots|weighings|health|reproduction|nutrition|expenses|profile|dashboard|me)(?:\/|\?|$)/);return match?match[1]:'painel';}
 function record(kind,path,method,error){
  try{const k=scope();if(!k)return;const rows=read();rows.push({at:new Date().toISOString(),kind:['api','runtime','guide','startup'].includes(kind)?kind:'runtime',area:area(path),method:['GET','POST','PUT','DELETE'].includes(method)?method:'',category:category(error)});sessionStorage.setItem(k,JSON.stringify(rows.slice(-LIMIT)));}catch(_){}
 }
 function report(){
  // Rebuild from a strict allowlist, including when browser storage was edited.
  const rows=read().map(r=>{const date=new Date(r.at);return Number.isFinite(date.getTime())?{at:date.toISOString(),kind:['api','runtime','guide','startup'].includes(r.kind)?r.kind:'runtime',area:['animals','lots','weighings','health','reproduction','nutrition','expenses','profile','dashboard','me','painel'].includes(r.area)?r.area:'painel',method:['GET','POST','PUT','DELETE'].includes(r.method)?r.method:'',category:['offline','conexao','acesso','operacao'].includes(r.category)?r.category:'operacao'}:null;}).filter(Boolean);
  return JSON.stringify({app:'Meu Gado',build:BUILD,online:navigator.onLine,screen:innerWidth<650?'celular':'computador',events:rows},null,2);
 }
 async function copy(){
  const out=document.getElementById('mgDiagnosticText'),status=document.getElementById('mgDiagnosticStatus');if(!out||!status)return;
  out.value=report();out.hidden=false;
  try{if(!navigator.clipboard?.writeText)throw Error();await navigator.clipboard.writeText(out.value);status.textContent='Diagnóstico copiado. Envie ao suporte junto com a descrição do problema.';}catch(_){out.focus();out.select();status.textContent='Selecione e copie o diagnóstico abaixo para enviar ao suporte.';}
 }
 window.MGDiagnostics={record,report};
 window.addEventListener('error',e=>record('runtime','','',e.error));
 window.addEventListener('unhandledrejection',e=>record('runtime','','',e.reason));
 const help=document.getElementById('ajuda');
 if(help){const box=document.createElement('details');box.className='mg-diagnostics';box.innerHTML='<summary>Diagnóstico para o suporte</summary><p>Se ocorrer um problema, copie os códigos técnicos desta sessão. O diagnóstico não inclui senhas, e-mail, dados dos animais ou conteúdo dos formulários. Nada é enviado automaticamente.</p><button class="btn secondary" type="button">Copiar diagnóstico</button><p id="mgDiagnosticStatus" role="status" aria-live="polite"></p><textarea id="mgDiagnosticText" aria-label="Diagnóstico técnico para copiar" readonly hidden></textarea>';box.querySelector('button').addEventListener('click',copy);help.append(box);}
})();
