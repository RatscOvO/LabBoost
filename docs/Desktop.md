# Nene OS 6.0 Preview 3.1

基于 main 1241831。工作台与终端共用 Studio 页面，桌面端以 Electron preload 提供文件共享。浏览器版不挂载共享池。Windows 工具箱仍由原启动器的选项 2 打开。

## 构建 Windows x64 便携目录

使用 Node 24 和 Python 3（测试 ZIP64 完整性），在仓库根目录执行以下命令。将 [Electron 45.7.0 的 win32-x64 官方 ZIP](https://github.com/electron/electron/releases/download/v45.7.0/electron-v45.7.0-win32-x64.zip) 解压到一个单独目录，在运行前核对 SHA-256。此版本使用的摘要为 911cf1d9f6f0af55971f53a3e316b5c22706eaba6c54095f976446932c3cfd82。

```powershell
npm ci --prefix studio --omit=optional --ignore-scripts --no-audit
node --test studio/test.cjs desktop/test.cjs studio/pool-sftp.test.cjs
npm install --prefix desktop --no-save --package-lock=false --ignore-scripts resedit@3.1.1
$env:LABBOOST_ICON = '1'
node desktop/package-win.cjs C:\build\electron-win32-x64 C:\build\LabBoost
```

输出目录必须是新目录。移除 LABBOOST_ICON 环境变量可跳过图标与版本资源修改。启动使用输出目录内的 LabBoost.exe。保留 DLL 和资源目录。

## 传输协议和限制

- TCP 43187 只在选定的私网接口提供共享文件，UDP 43187 用于发现房主。Studio 自身仍然监听 127.0.0.1 随机端口。
- 共享码来自 12 个随机字节。每次请求和响应使用 AES-256-GCM，随机 IV，响应关联请求随机数。两台电脑时钟需相差不到两分钟。共享码是整个小组的访问凭证，组内成员不具备单独身份认证。文件 SHA-256 用于检查内容完整性，不能证明发布者身份。
- 房主维持在线目录，文件来源是成员各自的电脑。相同哈希合并，客户端并发拉取最多三块。内存预缓存默认关闭。详情见 desktop/QuickStart.txt。
- 预览包没有签名。发版前仍需实测 Windows 普通用户、中文路径、机房网卡、防火墙、双机发现、SSH 和多 GB 传输。测试脚本在同机回环地址模拟多个节点。
