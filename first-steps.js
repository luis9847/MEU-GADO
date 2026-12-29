(function(){
 'use strict';
 let forced=false,activeScope='';
 const descriptions=[
  ['farm','Sua fazenda','Confira os dados da propriedade e do responsável.','Conferir dados'],
  ['lot','Organize um lote','Agrupe os animais por pasto, fase ou manejo. Você pode usar o sistema sem lote.','Criar lote'],
  ['animal','Cadastre seu primeiro animal','Informe a identificação, categoria e o peso inicial, se souber.','Cadastrar animal'],
  ['weight','Registre uma pesagem','Selecione o animal e informe a data e o peso medido em kg.','Registrar pesagem']
 ];
 function state(){return window.mgFirstStepsRead?.()||null;}
 function key(s){return 'mg-first-steps-v1:'+s.userId+':'+s.farmId;}
 function hidden(s){try{return localStorage.getItem(key(s))==='hidden';}catch(_){return false;}}
 function refresh(){
  const root=document.getElementById('firstSteps'),s=state();
  if(!root)return;
  const nextScope=s?.userId+':'+s?.farmId;
  if(activeScope!==nextScope){forced=false;activeScope=nextScope;}
  if(!s?.userId||!s.farmId||!s.ready||!['owner','manager'].includes(s.role)||!s.canWrite){root.hidden=true;return;}
  const done=[true,s.hasLots,s.hasAnimals,s.hasWeights],count=done.filter(Boolean).length;
  const expanded=forced||(!hidden(s)&&count<4);
  root.hidden=false;
  root.innerHTML=`<div class="mg-steps-heading"><div><h2>Primeiros passos</h2><p>${count===4?'Tudo pronto para acompanhar sua fazenda.':'Um caminho simples para começar. Seu progresso acompanha os registros da fazenda.'}</p></div><button type="button" data-guide-toggle aria-expanded="${expanded}">${expanded?'Minimizar guia':'Abrir guia'}</button></div>`;
  if(!expanded)return;
  root.insertAdjacentHTML('beforeend',`<div class="mg-steps-progress"><label for="mgStepsProgress">${count} de 4 etapas concluídas</label><progress id="mgStepsProgress" max="4" value="${count}">${count}/4</progress></div><ol class="mg-steps-list">${descriptions.map((x,i)=>`<li class="${done[i]?'is-done':''}"><span class="mg-step-number" aria-hidden="true">${done[i]?'✓':i+1}</span><div><h3>${x[1]}${done[i]?'<small>Concluído</small>':''}</h3><p>${x[2]}</p><button type="button" data-guide-action="${x[0]}" ${i===3&&!s.hasAnimals?'disabled':''}>${done[i]?(i===0?'Conferir dados':'Ver registros'):x[3]}</button>${i===3&&!s.hasAnimals?'<small>Cadastre um animal para registrar sua pesagem.</small>':''}</div></li>`).join('')}</ol><p class="mg-steps-help">Precisa de orientação? <button type="button" data-guide-help>Abrir Ajuda</button>. O guia não cria registros automaticamente.</p>`);
 }
 async function go(action){
  const s=state();if(!s?.canWrite)return;
  if(action==='farm')return show('perfil');
  if(action==='lot'){if(s.hasLots)return show('lotes');openLot();document.getElementById('lotName')?.focus();return;}
  if(action==='animal'){if(s.hasAnimals)return show('animais');await openNewAnimal();document.getElementById('anum')?.focus();return;}
  if(action==='weight'&&s.hasAnimals){show('pesagem');document.getElementById('pageWeightAnimal')?.focus();}
 }
 document.addEventListener('click',async e=>{
  const root=e.target.closest('#firstSteps');if(!root)return;
  if(e.target.closest('[data-guide-toggle]')){
   const s=state();if(!s)return;
   const expanded=root.querySelector('[data-guide-toggle]').getAttribute('aria-expanded')==='true';
   forced=!expanded;try{localStorage.setItem(key(s),expanded?'hidden':'shown');}catch(_){}
   refresh();root.querySelector('[data-guide-toggle]')?.focus();
  }
  const action=e.target.closest('[data-guide-action]');
  if(action&&!action.disabled){try{await go(action.dataset.guideAction);}catch(error){window.MGDiagnostics?.record('guide','/api/animals','GET',error);alert('Não foi possível abrir o cadastro. Tente novamente ou fale com o suporte pelo menu Ajuda.');}}
  if(e.target.closest('[data-guide-help]'))show('ajuda');
 });
 window.mgFirstSteps={refresh};
 refresh();
})();
