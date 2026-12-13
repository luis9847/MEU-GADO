/* Show Google sign-in only when the project's provider is configured. */
(function(){
 'use strict';
 async function init(){
  const host=document.getElementById('mgGoogleLogin');if(!host)return;
  try{
   const response=await fetch(window.MG_SB_URL+'/auth/v1/settings',{headers:{apikey:window.MG_SB_KEY}});
   if(!response.ok)return;
   const settings=await response.json();if(settings.external?.google!==true)return;
   const button=document.createElement('button');button.type='button';button.textContent='Entrar com Google';button.className='mg-google-login';
   button.style.cssText='width:100%;min-height:44px;margin:12px 0;border:1px solid #cad8d0;border-radius:10px;background:white;color:#17352b;font:inherit;cursor:pointer';
   button.addEventListener('click',async()=>{
    const error=document.getElementById('mgGoogleLoginError');error.textContent='';button.disabled=true;
    try{
     const remember=document.getElementById('rememberMe')||document.getElementById('mgTestLoginRemember');
     sessionStorage.setItem('mg-auth-storage-mode',remember?.checked===false?'session':'persistent');
     const result=await mgSb.auth.signInWithOAuth({provider:'google',options:{redirectTo:location.origin+'/'}});
     if(result.error)throw result.error;
    }catch(_e){error.textContent='Não foi possível iniciar o acesso com Google. Tente novamente ou entre com e-mail e senha.';button.disabled=false;}
   });
   host.prepend(button);
  }catch(_e){/* Email/password remains available if discovery is unavailable. */}
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
