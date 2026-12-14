const fs=require('node:fs'),path=require('node:path');
function gate(file){
 let data={};
 try{data=JSON.parse(fs.readFileSync(file,'utf8'))||{}}catch{}
 let fails=data.fails===1?1:0,until=Math.min(Number(data.until)||0,Date.now()+60000);
 return {
  remaining:()=>Math.max(0,Math.ceil((until-Date.now())/1000)),
  verify(value){
   if(Date.now()<until)return 'locked';
   const pass=value==='Ratsc';
   fails=pass?0:fails+1;until=0;
   if(fails>=2){until=Date.now()+60000;fails=0}
   fs.writeFileSync(file,JSON.stringify({fails,until}),{mode:0o600});
   return pass?'ok':until?'locked':'retry'
  }
 }
}
module.exports={gate};
