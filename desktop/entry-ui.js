const form=document.querySelector('form'),field=document.querySelector('input'),button=document.querySelector('button'),message=document.querySelector('p');
form.onsubmit=async e=>{
 e.preventDefault();if(button.disabled)return;
 button.disabled=true;
 const result=await window.authorCheck(field.value);field.value='';
 if(!result){message.textContent='姓名不正确，还可以尝试一次。';button.disabled=false;field.focus()}
};
