/* One challenge per visible form. Tokens remain single-use and server-verified. */
(function(root){
 'use strict';
 const controllers=new Set();
 function create({target,sitekey,isActive,onToken}){
  let widget=null,timer=null,started=0,token=null,blocked=false;
  const controls=document.createElement('div');controls.className='mg-auth-challenge-status';controls.hidden=true;
  const message=document.createElement('span'),retry=document.createElement('button');
  message.setAttribute('role','status');message.setAttribute('aria-live','polite');
  retry.type='button';retry.textContent='Tentar verificação novamente';retry.hidden=true;
  controls.append(message,retry);(target.closest('.captcha-wrap')||target).after(controls);
  function setToken(value){token=value;onToken(value);}
  function status(text,failed=false){controls.hidden=!isActive();message.textContent=text;retry.hidden=!failed;}
  function stopTimer(){if(timer!==null){clearTimeout(timer);timer=null;}}
  function fail(){stopTimer();blocked=true;setToken(null);status('A verificação não foi concluída. Confira sua conexão e tente novamente.',true);}
  function dispose(){
   stopTimer();started=0;blocked=false;setToken(null);
   if(widget!==null){try{root.turnstile?.remove(widget);}catch(_e){}widget=null;}
   controls.hidden=true;
  }
  function ensure(){
   if(!isActive()){dispose();return;}
   if(widget!==null||timer!==null||blocked)return;
   if(!started)started=Date.now();
   if(!root.turnstile){
    if(Date.now()-started>=15000){fail();return;}
    status('Carregando a verificação de segurança…');timer=setTimeout(()=>{timer=null;ensure();},250);return;
   }
   status('Verificando segurança…');
   try{
    widget=root.turnstile.render(target,{
     sitekey,theme:'light',language:'pt-BR',size:'flexible',appearance:'interaction-only',
     retry:'never','refresh-expired':'auto','refresh-timeout':'manual',
     callback(value){if(!isActive()){dispose();return;}blocked=false;setToken(value);status('Verificação concluída. Você já pode continuar.');},
     'expired-callback'(){setToken(null);status('A verificação expirou. Aguarde sua renovação ou tente novamente.',true);},
     'error-callback':fail,'timeout-callback':fail
    });
   }catch(_e){fail();}
  }
  function reset(){dispose();ensure();}
  retry.onclick=reset;
  const api={ensure,reset,dispose,sync(){if(!isActive())dispose();}};controllers.add(api);return api;
 }
 // Closing a form stops its refresh and loading work immediately.
 function observe(){new MutationObserver(()=>{for(const c of controllers)c.sync();}).observe(document.body,{subtree:true,attributes:true,attributeFilter:['class']});}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',observe,{once:true});else observe();
 root.MGAuthChallenge={create};
})(window);
