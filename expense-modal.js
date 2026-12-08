/* Lock background scrolling without losing position or another modal's state. */
(function(){
 'use strict';
 const modal=document.getElementById('expenseModal');if(!modal)return;
 let frame=null,lock=null;
 function viewport(){
  frame=null;if(!modal.classList.contains('show'))return;
  const v=window.visualViewport;
  modal.style.setProperty('--mg-expense-viewport-height',(v?v.height:innerHeight)+'px');
  modal.style.setProperty('--mg-expense-viewport-top',(v?v.offsetTop:0)+'px');
 }
 function schedule(){if(frame===null)frame=requestAnimationFrame(viewport);}
 function sync(){
  const open=modal.classList.contains('show'),body=document.body;
  if(open){
   if(!lock){
    const props=['position','top','left','right','width','overflow'];
    lock={x:scrollX,y:scrollY,styles:props.map(p=>[p,body.style.getPropertyValue(p),body.style.getPropertyPriority(p)])};
    body.classList.add('mg-expense-modal-open');
    body.style.position='fixed';body.style.top=-lock.y+'px';body.style.left='0';
    body.style.right='0';body.style.width='100%';body.style.overflow='hidden';
    modal.querySelector('.expense-modal-fields').scrollTop=0;
   }
   schedule();
  }else if(lock){
   if(frame!==null){cancelAnimationFrame(frame);frame=null;}
   const previous=lock;lock=null;
   for(const [p,value,priority] of previous.styles){if(value)body.style.setProperty(p,value,priority);else body.style.removeProperty(p);}
   body.classList.remove('mg-expense-modal-open');
   modal.style.removeProperty('--mg-expense-viewport-height');modal.style.removeProperty('--mg-expense-viewport-top');
   window.scrollTo({left:previous.x,top:previous.y,behavior:'instant'});
  }
 }
 new MutationObserver(sync).observe(modal,{attributes:true,attributeFilter:['class']});
 window.addEventListener('resize',schedule);window.addEventListener('orientationchange',schedule);
 if(window.visualViewport){visualViewport.addEventListener('resize',schedule);visualViewport.addEventListener('scroll',schedule);}
 sync();
})();
