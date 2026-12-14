'use strict';
// A stored ZIP64 assembled from metadata and source ranges. No temporary VM copy.
const fs=require('node:fs/promises'),path=require('node:path');
const {crc32}=require('node:zlib'),{createHash}=require('node:crypto');
const u16=n=>{const b=Buffer.alloc(2);b.writeUInt16LE(n);return b};
const u32=n=>{const b=Buffer.alloc(4);b.writeUInt32LE(n);return b};
const u64=n=>{const b=Buffer.alloc(8);b.writeBigUInt64LE(BigInt(n));return b};
const cat=(...a)=>Buffer.concat(a),large=u32(0xffffffff);
function verify(stat,e){
 if(!stat.isFile()||stat.ino!==e.ino||stat.size!==e.size||stat.mtimeMs!==e.time)throw Error('目录内容已变化，请关机后重新共享')
}
async function folder(root,job,check){
 const entries=[],segments=[],directory=[],hash=createHash('sha256');
 let offset=0;
 const push=buf=>{segments.push({offset,buf});hash.update(buf);offset+=buf.length};
 const base=path.basename(root);
 if(!base)throw Error('请选择具体文件夹，不能共享整个磁盘');
 async function walk(file,name){
  check();
  const s=await fs.lstat(file);
  if(s.isSymbolicLink()||(!s.isFile()&&!s.isDirectory()))throw Error('文件夹含链接或特殊文件，请移出后重试');
  if(/\.lck$/i.test(name))throw Error('发现虚拟机锁文件，请先确认虚拟机已完全关机');
  if(/[\\:\x00-\x1f]/.test(name)||Buffer.byteLength(name)>65000)throw Error('目录含不兼容的文件名');
  const dir=s.isDirectory();
  entries.push({file,name:Buffer.from(name+(dir?'/':'')),dir,size:dir?0:s.size,time:s.mtimeMs,ino:s.ino});
  if(!dir)job.total+=s.size;
  if(!Number.isSafeInteger(job.total))throw Error('目录总大小超出本机精确寻址范围');
  if(dir)for(const child of (await fs.readdir(file)).sort())await walk(path.join(file,child),name+'/'+child)
 }
 await walk(root,base);job.label='生成 ZIP64 索引 · '+base;
 for(const e of entries){
  check();
  const start=offset,date=new Date(e.time),day=((Math.max(1980,Math.min(2107,date.getFullYear()))-1980)<<9)|((date.getMonth()+1)<<5)|date.getDate();
  const time=date.getHours()<<11|date.getMinutes()<<5|date.getSeconds()>>1;
  const common=cat(u16(45),u16(e.dir?2048:2056),u16(0),u16(time),u16(day));
  const sizes=cat(large,large,u16(e.name.length));
  const extra=cat(u64(e.size),u64(e.size));
  push(cat(u32(0x04034b50),common,u32(0),sizes,u16(20),e.name,u16(1),u16(16),extra));
  let crc=0;
  if(!e.dir){
   const handle=await fs.open(e.file,'r');
   try{
    verify(await handle.stat(),e);
    if(e.size)segments.push({offset,e});
    let seen=0;
    for await(const b of handle.createReadStream({autoClose:false,highWaterMark:1048576})){
     check();hash.update(b);crc=crc32(b,crc);seen+=b.length;job.done+=b.length
    }
    verify(await handle.stat(),e);
    if(seen!==e.size)throw Error('读取文件不完整');
    offset+=seen
   }finally{await handle.close()}
   push(cat(u32(0x08074b50),u32(crc),extra))
  }
  directory.push(cat(u32(0x02014b50),u16(45),common,u32(crc),sizes,u16(28),Buffer.alloc(6),u32(e.dir?16:0),large,e.name,u16(1),u16(24),extra,u64(start)))
 }
 const central=offset;
 for(const b of directory)push(b);
 const end=offset;
 push(cat(u32(0x06064b50),u64(44),u16(45),u16(45),Buffer.alloc(8),u64(entries.length),u64(entries.length),u64(end-central),u64(central),
  u32(0x07064b50),u32(0),u64(end),u32(1),u32(0x06054b50),u32(0),large,large,large,u16(0)));
 const size=offset;
 async function read(pos,length){
  let l=0,r=segments.length;
  while(l+1<r){const mid=Math.floor((l+r)/2);if(segments[mid].offset<=pos)l=mid;else r=mid}
  const out=Buffer.alloc(length);
  let done=0;
  while(done<length){
   const {buf,e,offset}=segments[l++],at=pos+done-offset;
   const count=Math.min(length-done,(buf?buf.length:e.size)-at);
   if(buf)buf.copy(out,done,at,at+count);
   else{
    const h=await fs.open(e.file,'r');
    try{
     verify(await h.stat(),e);
     if((await h.read(out,done,count,at)).bytesRead!==count)throw Error('目录文件读取不完整')
    }finally{await h.close()}
   }
   done+=count
  }
  return out
 }
 return {root,name:base+'.zip',id:hash.digest('hex'),size,read}
}
module.exports={folder};
