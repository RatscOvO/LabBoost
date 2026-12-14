'use strict';
const fs=require('node:fs/promises'),path=require('node:path'),{createHash,randomUUID}=require('node:crypto');
const config=/\.(vmx|vbox)$/i;
const blocked=/\.(lck|vmss|sav|lock|part|vbox-tmp)$/i;
const disks=/\.(vmdk|vdi|vhdx?|qcow2)$/i;
const same=(a,b)=>path.resolve(a).toLowerCase()===path.resolve(b).toLowerCase();
const inside=(a,b)=>{const rel=path.relative(a,b);return !path.isAbsolute(rel)&&rel!=='..'&&!rel.startsWith('..'+path.sep)};
const exists=async p=>{try{await fs.lstat(p);return true}catch(e){if(e.code!=='ENOENT')throw e;return false}};
function name(s){
 if(typeof s!=='string'||!s.trim()||s!==s.trim()||s.length>180||/[\\/:*?"<>|\x00-\x1f]|[. ]$|^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)/i.test(s))throw Error('请输入有效文件夹名，不能使用路径或保留名');
 return s
}
async function regular(p){
 const st=await fs.lstat(p);
 if(st.isSymbolicLink()||(!st.isDirectory()&&!st.isFile())||st.isFile()&&st.nlink!==1)throw Error('存在链接或特殊文件，已跳过');
 return st
}
async function inspect(root,protect=[]){
 if(path.dirname(root)===root||protect.some(p=>p&&inside(root,p)))throw Error('不能移动磁盘根目录、用户目录或程序所在目录');
 if(!(await regular(root)).isDirectory()||!same(root,await fs.realpath(root)))throw Error('请使用真实目录');
 const entries=[],configs=[],refs=[];let bytes=0,disksFound=0;
 async function walk(dir,depth){
  if(depth>20)throw Error('目录过深');
  for(const n of (await fs.readdir(dir)).sort()){
   if(entries.length>=12000)throw Error('目录过大，请检查是否为独立虚拟机目录');
   if(blocked.test(n))throw Error('发现锁、挂起或未完成文件，请完全关机后重试');
   const file=path.join(dir,n),s=await regular(file);
   const rel=path.relative(root,file);
   entries.push({rel,dir:s.isDirectory(),bytes:s.size,time:s.mtimeMs,ino:s.ino});
   if(s.isDirectory()){await walk(file,depth+1);continue}
   bytes+=s.size;if(disks.test(n))disksFound++;
   if(config.test(n)){
    if(depth||configs.length)throw Error('目录中有多台或嵌套虚拟机，请分开整理');
    if(s.size>4*1024**2)throw Error('配置文件异常');
    const raw=await fs.readFile(file,'utf8');
    if(!(/\.vmx$/i.test(n)?/^\s*(?:config\.version|virtualHW\.version)\s*=/im:/<Machine\b/i).test(raw))throw Error('未识别到有效配置');
    configs.push(n);
    for(const m of raw.matchAll(/(?:fileName|location|workingDir|snapshotDirectory|snapshotFolder|nvram|extendedConfigFile|checkpoint\.vmState)\s*=\s*"([^"]+)"/gi)){
     if(disks.test(m[1])||/\.(nvram|vmxf|vmsn)$/i.test(m[1])||/^(workingDir|snapshotDirectory|snapshotFolder)/i.test(m[0]))refs.push([dir,m[1],disks.test(m[1])])
    }
   }
   if(/\.vmdk$/i.test(n)){
    const h=await fs.open(file,'r');
    try{
     const b=Buffer.alloc(Math.min(s.size,65536));await h.read(b,0,b.length,0);
     for(const m of b.toString('latin1').matchAll(/(?:parentFileNameHint\s*=\s*|(?:RW|RDONLY|NOACCESS)\s+\d+\s+\w+\s+)"([^"]+)"/gi))refs.push([dir,m[1],true])
    }finally{await h.close()}
   }
  }
 }
 await walk(root,0);
 if(!configs.length||!disksFound)throw Error('缺少配置或本地虚拟磁盘');
 for(const [base,ref,must] of refs){
  const filename=path.resolve(base,ref.replaceAll('\\',path.sep));
  if(path.win32.isAbsolute(ref)||path.isAbsolute(ref)||!inside(root,filename)||must&&!(await exists(filename)))throw Error('发现绝对路径、外部依赖或缺失磁盘，请在虚拟化软件中检查');
 }
 return {entries,bytes,config:configs[0],disks:disksFound}
}
async function discover(roots,protect){
 const rows=[],visited=new Set();let skipped=0,limited=false;
 async function visit(root,depth){
  if(visited.size>=4000||rows.length>=100){limited=true;return}
  if(visited.has(root.toLowerCase()))return;visited.add(root.toLowerCase());
  try{
   if((await fs.lstat(root)).isSymbolicLink())return;
   const files=await fs.readdir(root,{withFileTypes:true});
   const cfg=files.find(f=>config.test(f.name));
   if(cfg){
    const row={id:randomUUID(),root,name:path.basename(root),config:cfg.name};
    try{const info=await inspect(root,protect);row.bytes=info.bytes;row.disks=info.disks;row.signature=JSON.stringify(info.entries)}
    catch(e){row.problem=e.message}
    rows.push(row);if(!row.problem)return
   }
   if(depth<5)for(const f of files)if(f.isDirectory()&&!f.isSymbolicLink()&&!/^(Windows|Program Files.*|ProgramData|AppData|node_modules|System Volume Information|\$.*|\.git)$/i.test(f.name))await visit(path.join(root,f.name),depth+1)
  }catch{skipped++}
 }
 for(const root of roots)await visit(root,0);
 return {rows,limited,skipped}
}
async function hash(file,advance){
 const h=createHash('sha256'),stream=require('node:fs').createReadStream(file,{highWaterMark:1024*1024});
 for await(const b of stream){h.update(b);advance(b.length)}
 return h.digest('hex')
}
async function relocate(row,target,{protect=[],trash,progress=()=>{},forceCopy=false}={}){
 const src=row.root;
 if(inside(src,target))throw Error('目标不能位于源目录内');
 const check=async()=>{
  const info=await inspect(src,protect);
  if(row.signature!==JSON.stringify(info.entries))throw Error('扫描后文件发生变化，请重新扫描');
  return info
 };
 const info=await check(),parent=path.dirname(target);
 if(!same(parent,await fs.realpath(parent))||await exists(target))throw Error('目标已存在或路径包含链接');
 if(!forceCopy){
  try{await fs.rename(src,target);return '已移动'}catch(e){if(e.code!=='EXDEV')throw e}
 }
 const disk=await fs.statfs(parent);
 if(disk.bavail*disk.bsize<info.bytes)throw Error('目标可用空间不足');
 const temp=await fs.mkdtemp(path.join(parent,'.LabBoost-copy-'));
 let done=0;
 try{
  for(const e of info.entries){
   const from=path.join(src,e.rel),to=path.join(temp,e.rel);
   if(e.dir){await fs.mkdir(to);continue}
   await regular(from);
   progress('复制',done,info.bytes*3,e.rel);
   await fs.copyFile(from,to,1);done+=e.bytes;
   const advance=n=>{done+=n;progress('校验',done,info.bytes*3,e.rel)};
   if(await hash(from,advance)!==await hash(to,advance))throw Error('复制校验失败');
   await fs.utimes(to,new Date(),new Date(e.time))
  }
  await check();
  const copy=await inspect(temp);
  if(copy.entries.length!==info.entries.length||copy.entries.some((e,i)=>e.rel!==info.entries[i].rel||e.dir!==info.entries[i].dir||(!e.dir&&e.bytes!==info.entries[i].bytes)))throw Error('目录校验不一致');
  if(await exists(target))throw Error('目标已存在');
  await fs.rename(temp,target)
 }catch(e){throw Error(e.message+'。原件保留，未完成副本位于 '+temp)}
 try{await check();if(trash){await trash(src);return '跨盘校验完成，原目录已送入回收站'}}
 catch(e){return '已校验复制，原目录清理未完成，请检查原位置。'+e.message}
 return '已校验复制，原件保留'
}
module.exports={name,discover,relocate,inside,exists};
