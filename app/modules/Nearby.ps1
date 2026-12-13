# 同学互传。仅用户开启后在选定网卡监听，接收目录不与扫码共享目录混用。
$script:LabPeer = $null
$script:LabPeerFolder = ""

function Get-LabPeerInterfaces {
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne "Up" -or $nic.NetworkInterfaceType -in @("Loopback","Tunnel")) { continue }
        try {
            $properties = $nic.GetIPProperties()
            foreach ($entry in $properties.UnicastAddresses) {
                if ($entry.Address.AddressFamily -ne "InterNetwork" -or -not $entry.IPv4Mask) { continue }
                $ip = $entry.Address.ToString()
                if ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|169\.254\.)') { continue }
                $bits = [Convert]::ToString([BitConverter]::ToUInt32($entry.IPv4Mask.GetAddressBytes(),0),2).Replace("0","").Length
                if ($bits -lt 8 -or $bits -gt 30) { continue }
                @{ ip=$ip; mask=$entry.IPv4Mask.ToString(); label=("$($nic.Name) · $ip/$bits"); gateway=($properties.GatewayAddresses.Count -gt 0) }
            }
        } catch { continue }
    }
}
function New-LabPeerCertificate {
    # Windows PowerShell's default CSP exposes a read-only KeySize.
    $rsa = if ($PSVersionTable.PSEdition -eq 'Desktop') {
        [Security.Cryptography.RSACng]::new(2048)
    } else {
        [Security.Cryptography.RSA]::Create(2048)
    }
    $cert = $null
    try {
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=LabBoost",$rsa,
            [Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $cert = $request.CreateSelfSigned([DateTimeOffset]::Now.AddMinutes(-5),[DateTimeOffset]::Now.AddDays(1))
        $bytes = $cert.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx)
        return [Security.Cryptography.X509Certificates.X509Certificate2]::new($bytes)
    } finally {
        if ($cert) { $cert.Dispose() }
        $rsa.Dispose()
    }
}
function Initialize-LabPeerType {
    if ("LabNearby" -as [type]) { return }
    $source = @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Net.Security;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;
using System.Threading;

// Only exchange offers and bytes. No remote directory listing or path-based reads.
public sealed class LabNearby : IDisposable {
    const int Port = 39714;
    readonly IPAddress local, mask;
    readonly string inbox;
    readonly X509Certificate2 certificate;
    readonly TcpListener listener;
    UdpClient discovery, beacon;
    readonly object gate = new object();
    readonly Dictionary<string,DateTime> seen = new Dictionary<string,DateTime>();
    volatile bool closed;
    public readonly string Code;
    public volatile string Notice = "";
    sealed class Job {
        public string id=Guid.NewGuid().ToString("N"), address, phase="connecting", message="";
        public string[] names;
        public long[] sizes;
        public long total, done;
        public int finished;
        public TcpClient client;
        public HttpListenerContext context;
        public bool accepted, answered;
    }
    Job incoming, outgoing;
    public class View {
        public string id, address, phase, message;
        public string[] names;
        public long total, done;
        public int finished;
    }
    public View Progress(bool receive) {
        lock(gate) {
            Job j=receive ? incoming : outgoing;
            if(j==null) return null;
            return new View { id=j.id,address=j.address,phase=j.phase,message=j.message,
                names=j.names, total=j.total,done=Interlocked.Read(ref j.done),finished=j.finished };
        }
    }
    static string Fingerprint(X509Certificate cert) {
        using(var sha=SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(cert.GetRawCertData())).Replace("-","").Substring(0,20);
    }
    static uint Number(IPAddress a) {
        byte[] b=a.GetAddressBytes();
        if(b.Length!=4) throw new ArgumentException("仅支持 IPv4");
        return ((uint)b[0]<<24)|((uint)b[1]<<16)|((uint)b[2]<<8)|b[3];
    }
    public static bool OnLink(IPAddress local,IPAddress mask,IPAddress other) {
        if(other.AddressFamily!=AddressFamily.InterNetwork) return false;
        uint a=Number(local),b=Number(other),m=Number(mask),h=~m;
        return h>=3 && h<=0xFFFFFF && (h&(h+1))==0 && (a&m)==(b&m)
            && a!=b && (b&h)!=0 && (b&h)!=h && (b>>24)>0 && (b>>24)<224;
    }
    public LabNearby(IPAddress ip,IPAddress netmask,string folder,X509Certificate2 cert) {
        local=ip; mask=netmask; inbox=folder; certificate=cert;
        Code=ip.ToString()+"/"+Fingerprint(cert);
        listener=new TcpListener(local,Port);
        listener.Start(6);
        new Thread(ReceiveLoop){IsBackground=true}.Start();
        try {
            discovery=new UdpClient(Port,AddressFamily.InterNetwork);
            discovery.Client.ReceiveTimeout=900;
            beacon=new UdpClient(new IPEndPoint(local,0));
            beacon.EnableBroadcast=true;
            beacon.Ttl=1;
            new Thread(Discover){IsBackground=true}.Start();
        } catch { Notice="自动发现不可用，请使用连接码"; }
    }
    public string[] Peers() {
        lock(gate) {
            var keys=new List<string>(seen.Keys);
            foreach(string key in keys) if(seen[key]<DateTime.UtcNow) seen.Remove(key);
            return new List<string>(seen.Keys).ToArray();
        }
    }
    void Discover() {
        byte[] target=local.GetAddressBytes(),bits=mask.GetAddressBytes();
        for(int i=0;i<4;i++) target[i]=(byte)(target[i]|(~bits[i]&255));
        var dst=new IPEndPoint(new IPAddress(target),Port);
        var hello=Encoding.ASCII.GetBytes("LabBoost54 "+Code);
        DateTime next=DateTime.MinValue;
        IPEndPoint src=new IPEndPoint(IPAddress.Any,0);
        while(!closed) {
            if(DateTime.UtcNow>=next) {
                next=DateTime.UtcNow.AddSeconds(3);
                try { beacon.Send(hello,hello.Length,dst); }
                catch { Notice="网络限制了广播，可改用连接码"; }
            }
            try {
                byte[] msg=discovery.Receive(ref src);
                if(msg.Length>64 || !OnLink(local,mask,src.Address)) continue;
                string value=Encoding.ASCII.GetString(msg);
                string prefix="LabBoost54 "+src.Address.ToString()+"/";
                if(!value.StartsWith(prefix,StringComparison.Ordinal) ||
                    !Regex.IsMatch(value.Substring(prefix.Length),@"\A[A-F0-9]{20}\z")) continue;
                string peer=value.Substring(11);
                lock(gate) {
                    if(seen.Count<128 || seen.ContainsKey(peer)) seen[peer]=DateTime.UtcNow.AddSeconds(12);
                }
            } catch(SocketException e) {
                if(e.SocketErrorCode!=SocketError.TimedOut) Thread.Sleep(200);
            } catch { if(!closed) Thread.Sleep(200); }
        }
    }
    static string Line(Stream s) {
        var b=new StringBuilder();
        while(b.Length<=2048) {
            int x=s.ReadByte();
            if(x==10) return b.ToString();
            if(x<32 || x>126) break;
            b.Append((char)x);
        }
        throw new IOException("传输清单不完整");
    }
    public static string CheckedName(string name) {
        if(name.Length<1 || name.Length>180 || name.Trim()!=name || name.EndsWith(".") ||
            Regex.IsMatch(name,@"[\\/:*?""<>|\p{Cc}\p{Cf}]|\A(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[0-9¹²³]|LPT[0-9¹²³])\s*(?:\.|\z)",RegexOptions.IgnoreCase))
            throw new IOException("文件名不适用于 Windows，请重命名后再传");
        return name;
    }
    static string Manifest(Job job,Stream stream) {
        if(Line(stream)!="LB54") throw new IOException("格式不兼容");
        int count=int.Parse(Line(stream));
        if(count<1 || count>64) throw new IOException("一次可选 1 到 64 个文件");
        var header=new StringBuilder("LB54\n"+count+"\n");
        job.names=new string[count]; job.sizes=new long[count];
        for(int i=0;i<count;i++) {
            long n=long.Parse(Line(stream));
            if(n<0) throw new IOException("文件大小无效");
            job.total=checked(job.total+n);
            job.names[i]=CheckedName(Uri.UnescapeDataString(Line(stream)));
            job.sizes[i]=n;
            header.Append(n+"\n"+Uri.EscapeDataString(job.names[i])+"\n");
        }
        return header.ToString();
    }
    static byte[] Pump(Job j,Stream input,Stream output,long remaining) {
        using(var sha=SHA256.Create()) {
            byte[] buffer=new byte[131072];
            while(remaining>0) {
                int count=input.Read(buffer,0,(int)Math.Min(remaining,buffer.Length));
                if(count<=0) throw new EndOfStreamException("文件传输中断");
                sha.TransformBlock(buffer,0,count,buffer,0);
                output.Write(buffer,0,count);
                remaining-=count;
                Interlocked.Add(ref j.done,count);
            }
            sha.TransformFinalBlock(buffer,0,0);
            return sha.Hash;
        }
    }
    static bool Busy(Job j) { return j!=null && j.phase!="done" && j.phase!="error"; }
    void Finish(Job j,string error) {
        lock(gate) {
            j.message=error??"全部文件已校验";
            j.phase=error==null?"done":"error";
            j.client.Close();
        }
    }
    public bool Answer(string id,bool accept) {
        lock(gate) {
            Job j=incoming;
            if(j==null || j.id!=id || j.phase!="waiting" || j.answered) return false;
            j.answered=true; j.accepted=accept;
            Monitor.PulseAll(gate);
            return true;
        }
    }
    public void Cancel(string id) {
        lock(gate) {
            foreach(Job j in new[]{incoming,outgoing}) if(Busy(j) && j.id==id) {
                j.answered=true; j.accepted=false;
                j.client.Close();
                if(j.context!=null) try { j.context.Request.InputStream.Close(); } catch {}
            }
            Monitor.PulseAll(gate);
        }
    }
    void ReceiveLoop() {
        while(!closed) {
            Job j=null;
            try {
                using(var tcp=listener.AcceptTcpClient()) {
                    var src=((IPEndPoint)tcp.Client.RemoteEndPoint).Address;
                    if(!OnLink(local,mask,src)) continue;
                    lock(gate) { if(closed) return; receivingClient=tcp; }
                    tcp.SendTimeout=tcp.ReceiveTimeout=10000;
                    using(var tls=new SslStream(tcp.GetStream(),false)) {
                        tls.AuthenticateAsServer(certificate,false,SslProtocols.Tls12,false);
                        var offer=new Job{client=tcp,address=src.ToString()};
                        Manifest(offer,tls);
                        j=offer;
                        lock(gate) {
                            if(closed) return;
                            incoming=j; j.phase="waiting";
                            if(!j.answered) Monitor.Wait(gate,90000);
                            if(!j.accepted || closed) {
                                tls.WriteByte(0);
                                throw new IOException("已拒绝或等待超时");
                            }
                            j.phase="transfer";
                        }
                        Directory.CreateDirectory(inbox);
                        if((File.GetAttributes(inbox)&FileAttributes.ReparsePoint)!=0) throw new IOException("收件箱不能是链接");
                        if(new DriveInfo(Path.GetPathRoot(inbox)).AvailableFreeSpace<j.total) {
                            tls.WriteByte(2); throw new IOException("收件盘可用空间不足");
                        }
                        tls.ReadTimeout=tls.WriteTimeout=45000;
                        tls.WriteByte(1);
                        for(int i=0;i<j.names.Length;i++) {
                            ReceiveFile(j,tls,i);
                            lock(gate) j.finished++;
                            tls.WriteByte(1);
                        }
                        Finish(j,null);
                    }
                }
            } catch(Exception e) {
                if(j!=null) Finish(j,e.Message);
                else if(!closed) Thread.Sleep(100);
            } finally { lock(gate) receivingClient=null; }
        }
    }
    TcpClient receivingClient;
    void ReceiveFile(Job j,Stream tls,int i) {
        string part=Path.Combine(inbox,Guid.NewGuid().ToString("N")+".part");
        try {
            byte[] digest;
            using(var file=new FileStream(part,FileMode.CreateNew,FileAccess.Write,FileShare.None,131072))
                digest=Pump(j,tls,file,j.sizes[i]);
            foreach(byte v in digest) if(tls.ReadByte()!=v) throw new IOException("SHA256 不一致，已丢弃未完成文件");
            string name=j.names[i];
            if(Regex.IsMatch(name,@"\.(lnk|scf|url|library-ms|search-ms|website|desktop|local|pif|settingcontent-ms)$|^desktop\.ini$",RegexOptions.IgnoreCase)) name+=".download";
            if(Path.DirectorySeparatorChar=='\\') {
                try { File.WriteAllText(part+":Zone.Identifier","[ZoneTransfer]\r\nZoneId=3\r\n"); }
                catch { if(Regex.IsMatch(name,@"\.(exe|dll|msi|bat|cmd|js|vbs|ps1|hta|scr|com)$",RegexOptions.IgnoreCase)) name+=".download"; }
            }
            for(int num=1;num<=9999;num++) {
                string dest=Path.Combine(inbox,num==1?name:Path.GetFileNameWithoutExtension(name)+" ("+num+")"+Path.GetExtension(name));
                try { File.Move(part,dest); return; }
                catch(IOException) { if(!File.Exists(dest) && !Directory.Exists(dest)) throw; }
            }
            throw new IOException("同名文件过多");
        } finally { if(File.Exists(part)) File.Delete(part); }
    }
    public void Send(HttpListenerContext context,string code) {
        string[] fields=code.Trim().ToUpperInvariant().Split('/');
        IPAddress addr;
        if(fields.Length!=2 || !IPAddress.TryParse(fields[0],out addr) || addr.ToString()!=fields[0] ||
            !OnLink(local,mask,addr) || !Regex.IsMatch(fields[1],@"\A[A-F0-9]{20}\z"))
            throw new ArgumentException("连接码无效，或不是所选网卡的同一 IPv4 子网");
        Job job;
        lock(gate) {
            if(closed || Busy(outgoing)) throw new IOException("发送通道未就绪或正在使用");
            outgoing=job=new Job{context=context,address=fields[0],client=new TcpClient(new IPEndPoint(local,0))};
        }
        new Thread(delegate(){ Transmit(job,addr,fields[1]); }){IsBackground=true}.Start();
    }
    void Transmit(Job job,IPAddress addr,string pin) {
        string error=null;
        try {
            Stream input=job.context.Request.InputStream;
            string manifest=Manifest(job,input);
            var client=job.client;
            client.ReceiveTimeout=client.SendTimeout=10000;
            IAsyncResult connect=client.BeginConnect(addr,Port,null,null);
            using(var wait=connect.AsyncWaitHandle) {
                if(!wait.WaitOne(6000)) throw new IOException("连接超时，请检查校园网隔离或防火墙");
                client.EndConnect(connect);
            }
            using(var tls=new SslStream(client.GetStream(),false,delegate(object s,X509Certificate c,X509Chain chain,SslPolicyErrors errors) {
                return c!=null && Fingerprint(c)==pin;
            })) {
                tls.AuthenticateAsClient("LabBoost",null,SslProtocols.Tls12,false);
                byte[] head=Encoding.ASCII.GetBytes(manifest);
                tls.Write(head,0,head.Length);
                lock(gate) job.phase="waiting";
                tls.ReadTimeout=105000;
                int status=tls.ReadByte();
                if(status!=1) throw new IOException(status==2?"对方空间不足":"对方拒绝、超时或连接中断");
                lock(gate) job.phase="transfer";
                tls.ReadTimeout=tls.WriteTimeout=45000;
                for(int i=0;i<job.names.Length;i++) {
                    byte[] digest=Pump(job,input,tls,job.sizes[i]);
                    tls.Write(digest,0,digest.Length);
                    if(tls.ReadByte()!=1) throw new IOException("未收到校验确认，请向对方核实");
                    lock(gate) job.finished++;
                }
            }
        } catch(AuthenticationException) { error="身份校验失败，请核对对方最新连接码"; }
        catch(Exception e) { error=e.Message; }
        finally {
            Finish(job,error);
            try {
                byte[] data=Encoding.UTF8.GetBytes(error==null?"{\"ok\":true}":"{\"ok\":false,\"message\":\"传输未完成，请查看发送记录\"}");
                var response=job.context.Response;
                response.ContentType="application/json; charset=utf-8";
                response.ContentLength64=data.Length;
                response.Close(data,false);
            } catch { try { job.context.Response.Abort(); } catch {} }
        }
    }
    public void Dispose() {
        lock(gate) {
            closed=true;
            listener.Stop();
            if(beacon!=null) beacon.Close();
            if(discovery!=null) discovery.Close();
            if(receivingClient!=null) receivingClient.Close();
            if(outgoing!=null && Busy(outgoing)) Cancel(outgoing.id);
            Monitor.PulseAll(gate);
        }
        certificate.Dispose();
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
}

function Invoke-LabPeerControl {
    param($Body)
    $ErrorActionPreference = "Stop"
    if ($Body.confirm -isnot [bool] -or -not $Body.confirm) { throw "请先确认" }
    switch ([string]$Body.op) {
        "start" {
            if ($script:LabPeer) { throw "互传已经开启" }
            $nic = Get-LabPeerInterfaces | Where-Object { $_.ip -eq [string]$Body.ip } | Select-Object -First 1
            if (-not $nic) { throw "网卡已失效，请刷新后重新选择" }
            Initialize-LabPeerType
            $desktop = [Environment]::GetFolderPath("Desktop")
            if (-not $desktop) { $desktop=$env:USERPROFILE }
            $script:LabPeerFolder = Join-Path $desktop "LabBoost_收件箱"
            $cert = New-LabPeerCertificate
            try {
                $script:LabPeer = [LabNearby]::new([ipaddress]$nic.ip,[ipaddress]$nic.mask,$script:LabPeerFolder,$cert)
            } catch { $cert.Dispose(); throw }
        }
        "stop" {
            if ($script:LabPeer) { $script:LabPeer.Dispose(); $script:LabPeer=$null }
        }
        "accept" { if (-not $script:LabPeer.Answer([string]$Body.id,$true)) { throw "这份请求已经失效" } }
        "decline" { if (-not $script:LabPeer.Answer([string]$Body.id,$false)) { throw "这份请求已经失效" } }
        "cancel" { $script:LabPeer.Cancel([string]$Body.id) }
        default { throw "互传操作无效" }
    }
    return @{ ok=$true }
}

function Get-LabPeerStatus {
    $peer = $script:LabPeer
    if (-not $peer) { return @{ ok=$true; active=$false; interfaces=@(Get-LabPeerInterfaces | Sort-Object gateway -Descending) } }
    return @{ ok=$true; active=$true; code=$peer.Code; peers=@($peer.Peers()); folder=$script:LabPeerFolder
        notice=$peer.Notice; incoming=$peer.Progress($true); outgoing=$peer.Progress($false) }
}
