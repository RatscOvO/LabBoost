'use strict';
const fs=require('node:fs'),path=require('node:path'),{randomBytes}=require('node:crypto');
function partial(row){return path.join(path.dirname(row.target),'.labboost-'+row.token+'.part')}
function valid(row){
 return row&&/^[a-f0-9]{64}$/.test(row.id)&&/^[a-f0-9]{24}$/.test(row.token)&&
 typeof row.name==='string'&&typeof row.target==='string'&&path.isAbsolute(row.target)&&
 Number.isSafeInteger(row.size)&&row.size>=0&&Number.isSafeInteger(row.done)&&row.done>=0&&row.done<=row.size&&
 (row.done===row.size||row.done%1048576===0)
}
class Transfers{
 constructor(pool,dir){
  this.baselines=new Map();this.pool=pool;this.dir=dir;this.file=path.join(dir,'nene-downloads-v1.json');this.rows=[];this.running=false;
  this.warning='';this.closing=false;
  fs.mkdirSync(dir,{recursive:true});
  if(fs.existsSync(this.file)){
   try{
    const rows=JSON.parse(fs.readFileSync(this.file,'utf8'));
    if(!Array.isArray(rows)||!rows.every(valid))throw Error();
    this.rows=rows.map(r=>({...r,state:'held',error:''}))
   }catch{this.warning='旧队列无法读取，未恢复任务。请保留下载目录中的 .part 文件。'}
  }
 }
 persist(){
  const tmp=this.file+'.tmp-'+randomBytes(8).toString('hex');
  try{
   fs.writeFileSync(tmp,JSON.stringify(this.rows),{flag:'wx',mode:0o600,flush:true});
   fs.renameSync(tmp,this.file)
  }catch(e){this.warning='队列保存失败，请检查本地磁盘。';try{fs.unlinkSync(tmp)}catch{}throw e}
 }
 view(){
  return {warning:this.warning,rows:this.rows.map(r=>({
   name:r.name,token:r.token,done:r.done,size:r.size,state:r.state,error:r.error,
   available:this.pool.lookup(r.id)?.size===r.size&&(!this.pool.offline||!!this.pool.lookup(r.id)?.guest)
  }))}
 }
 add(id,target,baseline){
  const f=this.pool.get(id);
  if(this.rows.some(r=>r.id===id||r.target.toLowerCase()===target.toLowerCase()))throw Error('相同文件或目标路径已在队列中');
  if(fs.existsSync(target))throw Error('同名文件已存在，请另选名称');
  const row={id,name:f.name,size:f.size,target,token:randomBytes(12).toString('hex'),done:0,state:'waiting'};
  if(!valid(row))throw Error('目标路径不正确');
  this.rows.push(row);try{this.persist()}catch(e){this.rows.pop();throw e}
  if(baseline)this.baselines.set(row.token,baseline);
  this.pump()
 }
 action(op,token){
  const i=this.rows.findIndex(r=>r.token===token),r=this.rows[i];
  if(!r||r.state==='active')throw Error('任务状态已改变');
  if(op==='discard'){
   const file=partial(r);
   if(fs.existsSync(file)){
    const stat=fs.lstatSync(file,{bigint:true});
    if(!stat.isFile()||String(stat.ino)!==r.ino)throw Error('临时文件已被替换，无法自动删除');
    fs.unlinkSync(file)
   }
   this.baselines.delete(token);this.rows.splice(i,1)
  }else if(op==='continue'){
   if(this.pool.lookup(r.id)?.size!==r.size||(this.pool.offline&&!this.pool.lookup(r.id)?.guest))throw Error('请先加入有相同内容的共享池');
   r.state='waiting';r.error=''
  }else if(op==='up'&&i>0&&this.rows[i-1].state!=='active'){
   this.rows.splice(i,1);this.rows.splice(i-1,0,r)
  }
  this.persist();this.pump()
 }
 async pump(){
  if(this.running||this.closing||this.pool.job)return;
  this.running=true;
  try{
   while(!this.closing){
    const r=this.rows.find(x=>x.state==='waiting');if(!r)break;
    r.state='active';
    try{
     if(this.pool.lookup(r.id)?.size!==r.size)throw Error('等待相同内容重新上线');
     await this.pool.download(r.id,r.target,{row:r,temp:partial(r),baseline:this.baselines.get(r.token),save:()=>this.persist()});
     this.rows.splice(this.rows.indexOf(r),1)
    }catch(e){
     if(r.cancel)this.rows.splice(this.rows.indexOf(r),1);
     else{r.state='held';r.error=this.closing?'':e.message}
    }
    this.baselines.delete(r.token);this.persist()
   }
  }catch(e){this.warning=e.message}
  finally{this.running=false}
 }
 cancel(){
  const r=this.rows.find(x=>x.state==='active');if(r)r.cancel=true;
  this.pool.cancel()
 }
 async close(){
  this.closing=true;this.pool.cancel();
  while(this.running)await new Promise(resolve=>setTimeout(resolve,25));
 }
}
module.exports={Transfers};
