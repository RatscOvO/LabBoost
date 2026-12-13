<p align="center">
  <img src="docs/nene/cover.jpg" alt="LabBoost · Nene OS，草薙宁宁与她的薄荷色实训工作台" width="100%">
</p>

<h1 align="center">LabBoost · Nene OS</h1>
<p align="center"><strong>把 Windows 机房电脑和 Linux 虚拟机放进同一个工作台。</strong><br>宁宁陪你切换终端、传作业、看负载，也会在下课前提醒你把文件带走。</p>
<p align="center"><a href="https://github.com/RatscOvO/LabBoost/tree/preview/nene-os-6"><strong>浏览 6.0 Preview 2</strong></a>　·　<a href="https://github.com/RatscOvO/LabBoost/archive/refs/heads/preview/nene-os-6.zip">下载预览版源码 ZIP</a>　·　<a href="https://github.com/RatscOvO/LabBoost/tree/preview/nene-os-6/linux">Linux 工具箱</a></p>

**当前分支说明**　这里是 v5.2.1 基础版。上方的预览分支包含宁宁、Linux Studio 和虚拟机联动，下载时请使用上方链接。

## 和宁宁一起上实训课

<img align="right" src="docs/nene/nene.png" alt="草薙宁宁" width="115">

给两台虚拟机分别起名 **Server** 和 **Client**。切换卡片就能回到各自的终端，打开文件页可以把配置文件拖到选中的机器。需要同时检查两台机器时，勾选目标、核对命令，再按主机查看结果。

宁宁会在任务执行、负载偏高或连接中断时改变提示。拖动她可以给终端让出位置，点击可以打开快捷菜单。在「工作台设置」中可以随时隐藏她。

![Nene OS 批量任务与虚拟机状态卡片，使用演示数据](docs/nene/studio.jpg)

*界面截图使用示例主机和模拟读数。*

| 想做什么 | 从哪里开始 |
| --- | --- |
| 同时看几台机器的状态 | 设备卡片每 5 秒更新，薄荷色曲线显示 CPU，紫色显示内存 |
| 从 Windows 操作 Linux | 每台虚拟机有独立的 SSH 终端，SFTP 支持双向传输 |
| 让宁宁帮忙排错 | 先看本机规则生成的诊断摘要，也可选用本地 Ollama。模型回答不会自动执行 |
| 把工具箱带进虚拟机 | 连接后选「发送 Linux 工具箱」，按提示在虚拟机运行脚本 |
| 没网也要练习 | 单独运行 Linux Studio，按 C 组合命令、W 看实时状态、T 预览主题 |

## 从 GitHub 源码启动

下载上方 **6.0 预览版源码** 并完整解压。源码不含便携版的 Node.js 运行环境和预装依赖。

- **Windows 联动工作台**　安装 Node.js 24 和 npm，双击根目录的 `Start-Nene.cmd`。首次启动需联网获取锁定版本的依赖，运行期间保留启动窗口。
- **Linux 独立工具箱**　把 `linux/lab.sh` 复制到虚拟机，运行 `bash lab.sh`。只读体检无需管理员权限。
- **Windows 基础工具箱**　双击 `启动-LabBoost.bat`。应用中心、同学互传和清理中心都从这里进入。

联动仅用于自己获准管理的实验机。确认 SSH 已启用，在虚拟机本地核对主机指纹再登录。网络页会新建备用配置，保留当前连接。请在虚拟机本地启用新配置，避免远程修改地址后失联。

<details>
<summary><strong>看看宁宁的八套配色和四种终端布局</strong></summary>

![宁宁主题试衣间，樱花色富士山与终端预览](docs/nene/looks.jpg)

在 Linux 工具箱中按 **T → S** 可以只试用临时终端，输入 `exit` 返回。桌面选项需主动开启，按 **T → R** 可单独恢复。实际效果取决于 Linux 桌面和终端版本。

</details>

> 这是以《世界计划》草薙宁宁为灵感的非官方同人主题，与原作及其权利方无隶属或官方合作关系。角色相关权利归原权利人所有。封面与图标基于用户提供的参考图创作，使用项目代码时请单独考虑角色素材的使用权限。


---

# LabBoost v5.2.1 — 机房极速工作站（本地 Web 控制台）

LabBoost 面向中国学校实训机房：校园网认证/代理/DNS、流氓软件残留、运行库与开发环境、常见系统异常。

## v5.2.1 热修（真机 P0）

- **.bat 注释纯英文 ASCII**：修复中文 rem 注释被 cmd.exe 截断报错，所有 .bat 纯 CRLF。
- **Web 控制台不再转圈**：`/api/status` 只读后台快照（CPU PerformanceCounter、内存/网络后台 Runspace 刷新），秒返；`/api/network` 无缓存时秒返“待测速”+注册表代理，不再同步测速堵死单线程服务；前端请求 8 秒超时、首屏错峰加载。

## v5.2.0 国内网络加速与旗舰体验

- **弹性下载引擎**：多源并发测速排序、连续失败 2 次会话熔断、`.part` + Range 断点续传、15 秒低于 5KB/s 看门狗切源、429/502/503/504 指数退避抖动、404/403 快失败；SHA256/签名校验失败删残片切源。
- **代理感知**：系统代理 + 7890/7897/10808/10809 本地端口探活，Web 端切换自动/直连/代理，死代理一键清理（备份原值）。
- **镜像全家桶**：pip/npm/GitHub/Go(goproxy.cn)/Rust(rsproxy)/Maven(阿里)/Conda(清华)/HuggingFace(hf-mirror) 一键切换与还原（winget 无官方镜像配置项，明确跳过）。
- **旗舰 UI**：Hero 状态横幅、骨架屏、SVG 空状态、面积图 Tooltip、网络链路镜像延迟灯与下载状态；任务队列动态追加/取消、场景预设导出导入 `.labpreset.json`、环境版本徽章、LAN 多文件批量上传进度速率。

## v5.1.0 液态玻璃与串行任务队列

- **必修**：Web 多选课程改为单任务队列串行执行（状态文件 + `/api/status` 实时日志，右下角悬浮任务胶囊进度环/日志抽屉），不再并发抢安装器锁/PATH；`killPort` 复用受保护进程白名单（系统关键进程 + 教学/认证软件名单）拒绝强杀；手机 LAN 页升级响应式毛玻璃，上传 + LabDrop 文件列表 `/files`/`/download` 下载 + 文字/代码剪贴板双向秒传 `/text`（内存最近 20 条，同一 Token）。
- **新增**：镜像源测速雷达 `/api/mirrors/bench`（清华/中科大/阿里/NPM/PyPI/GitHub 代理并发测速排名，一键应用最优源写入 config 并备份）；U 盘随身配置胶囊（VS Code settings+扩展清单、Git 非敏感配置、代码模板导出/导入 `LabProfile.zip`，绝不含密钥/Token，导入校验路径穿越、原设置自动备份）。
- **UI**：液态玻璃 mesh 渐变 + 双层高光描边 + 弹簧曲线微动效；Toast + 自定义确认弹窗（无原生 alert/confirm）；Ctrl+K 命令面板；亮色通透/护眼柔光/夜间玻璃三主题（localStorage 记住）；零外部 CDN，PS 5.1 兼容。

## v5.0.0 Web 控制台与目录结构

- 根目录只保留 `启动-LabBoost.bat`、`README.md`、`LICENSE`（及 `.github/`、`tests/`）；程序在 `app/`（`LabBoost.ps1`、`config.json`、`modules/`、`web/index.html`），快捷入口在 `shortcuts/`，构建工具在 `tools/`，变更日志在 `docs/CHANGELOG.md`。
- 双击 `启动-LabBoost.bat` 默认启动本地 Web 控制台：HttpListener 仅监听 `127.0.0.1` 随机端口，高熵 Token 鉴权，写操作仅 POST，零外部依赖/CDN，亮色毛玻璃 Bento 界面。五页：机房仪表盘、课程环境商店（含算法竞赛）、下机收尾中心（交作业打包 + Leave-Clean 隐私擦除）、局域网秒传 2.0（Token + LabDrop 隔离 + 二维码）、进程端口雷达与还原时光机。
- 命令行/TUI 兜底不变：`-Cli` 进原 TUI 菜单，`-Auto`/`-Yes`/`-SelfDestruct` 等静默参数不变。
- 修复流水线跳过步骤进度不递增、-CoursePreset 镜像检测失败回退。v4.3 修复了 v4.2 审查报告的 14 项阻断问题；v5.0.0 新增课程预设、下机交作业打包、运行前后对比与 UI 升级；v4.3.1 修复二阶段审查问题：**UAC 提权参数传递、注册表备份空格键名、下载哈希钉死、备份闸门拆分、非穿透遍历、局域网秒传鉴权**，并做克制的终端/报告 UI 改造（去 Emoji、[OK]/[WARN]/[ERR]/[SKIP]/[>>] 徽章、ANSI VT 配色失败回退、HTML 报告 KPI 卡片）。

> 设计理念参考了公开项目 Win11Debloat、Sophia Script、lab-setup 的克制、配置导入导出、可恢复、模块化、版本适配、DryRun、校验和与失败退出码思路；未复制其代码。
>
> v4.2 借鉴 ZyperWin++（https://github.com/ZyperWave/ZyperWinOptimize）的优化项说明、框选检查、配置导入导出、Appx 管理与垃圾清理进度等功能思路。该仓库未发现 LICENSE 文件，因此未复制其代码，相关功能均以 PowerShell 5.1 自行实现。

## 先只检查（推荐第一次使用）

```powershell
powershell -ExecutionPolicy Bypass -File .\app\LabBoost.ps1 -DryRun
```

DryRun 不改系统设置、不删除软件、不安装组件；但仍会写日志/诊断报告，并做镜像与校园网探测请求。DryRun 与导出/导入/恢复等写模式组合会直接拒绝（退出码 `1`）。发现问题时退出码为 `2`。

## 常用入口

- `启动-LabBoost.bat`：默认 Web 控制台（`--cli` 进 TUI 菜单）；固定 Windows PowerShell 5.1，提权取消与提权后失败严格区分，不会把流水线跑两遍。
- `shortcuts\全自动一键运行.bat`：全自动，先打印破坏清单并要求确认（传 `--yes` 才跳过该确认）。
- `shortcuts\幽灵模式-装完自动销毁.bat`：确认文案涵盖流水线范围与自毁；完成后自毁（跳过 pause 并切到 TEMP 避免锁目录），默认先把日志/报告复制到桌面。
- `shortcuts\一键导出最简便携包.bat`：导出完整程序包；缺文件会明确失败，不生成残缺包。

```powershell
.\app\LabBoost.ps1 -Auto                    # 打印破坏清单，确认后执行
.\app\LabBoost.ps1 -Auto -Yes               # 跳过流水线确认（不含 MEDIUM/高风险授权）
.\app\LabBoost.ps1 -Auto -Yes -IncludeMedium        # 另行确认 MEDIUM 清理
.\app\LabBoost.ps1 -Auto -Yes -ConfirmHighRisk      # 另行确认高风险修复（失效代理/Hosts/HKLM 策略等）
.\app\LabBoost.ps1 -Auto -Yes -EnvironmentClean     # 无 HIGH 命中时也做环境残留清理
.\app\LabBoost.ps1 -SafeMode -Auto          # 更克制：不删 MEDIUM、不启用 IFEO、不做环境清理
.\app\LabBoost.ps1 -SystemRepair            # 机房系统修复中心
.\app\LabBoost.ps1 -CheckCache              # 缓存大小/文件头/ZIP/签名/发布者/SHA256 检查
.\app\LabBoost.ps1 -RetryCenter             # 查看失败项并按类别重试
.\app\LabBoost.ps1 -ExportReport            # 导出 TXT/JSON/HTML 诊断报告
.\app\LabBoost.ps1 -ExportConfig .\my-config.json
.\app\LabBoost.ps1 -ImportConfig .\my-config.json   # schema 校验 + 关键 diff 确认
.\app\LabBoost.ps1 -RestoreBackup .\logs\backup_yyyyMMdd_HHmmss_PID
```

退出码：`0` 成功；`2` 部分失败、仍有残留、只检查发现问题或有预期步骤未执行；`1` 模块/配置/参数组合等致命错误。

## 下载信任（重要）

- 签名类安装包（VC++/ .NET / WebView2 / VS Code / Git / Everything）除 Authenticode 有效外，还强制校验签名发布者与期望名单匹配。
- **7-Zip 官方安装包无 Authenticode 签名**，因此钉死 24.09 版并在 `componentSha256.7zip` 内置其 SHA256 作为信任锚；哈希被清空时拒绝执行（fail-closed）。
- ZIP 类组件（aria2 1.37.0、JetBrains Mono 2.304、Snipaste 2.11.3、TrafficMonitor V1.85.1）已钉死版本，`componentSha256` 已填入经 winget/Homebrew 官方清单核对的 SHA256（不编造哈希；上游未自行发布 checksum 的已在 CHANGELOG 注明来源）。仍保留内含 exe 签名+发布者作为备选信任锚。
- 开发包（uv/Node/JDK/Maven/w64devkit）接入校验：uv 取官方 `.sha256`、Node 取官方 `SHASUMS256.txt`、JDK 取 Adoptium `.sha256.txt`、Maven 取 Apache 官方 `.sha512`、w64devkit 钉死 v2.12.0 内置哈希；取不到校验哈希时拒绝下载执行。`componentSha256.dev_*` 可覆盖为钉死哈希。
- 两者都不满足时，组件只下载不执行，并明确提示补哈希；第三方 GitHub 代理只作传输，信任锚是哈希/签名。预置的 aria2c 同样要过信任校验才激活。

## v4.2 安全优化中心（v4.3 已接线）

优化项绿/黄/红风险分级与说明、优化配置导入导出、Appx 清单与候选卸载（需确认，不删预置包；部分应用未必能在 Microsoft Store 重装）、过期临时文件清理（黄项，根目录白名单+containment/reparse 防护，系统 Temp 单独确认）、服务项清单与改为手动（先备份启动类型；还原只允许原 8 项白名单、拒绝 Disabled/未知项、逐项显示当前→目标且 `-Yes` 不绕过清单确认）。

全自动与 DryRun 会真正执行安全优化与授权状态只检查（受 `enableSafeOptimizeCheckInPipeline` 控制；DryRun 激活检测受 `activationCheckInDryRun` 控制），不自动卸载 Appx、不自动改服务、不自动清垃圾。优化档案导入会保存选择并真正执行：绿项直接检查，黄项逐项确认。

```powershell
.\app\LabBoost.ps1 -SafeOptimize          # 安全优化只检查
.\app\LabBoost.ps1 -AppxInventory         # Appx 清单
.\app\LabBoost.ps1 -JunkCleanup           # 垃圾清理（黄项，需确认；-Yes 非交互默认跳过系统 Temp，-IncludeSystemTemp 才包含）
.\app\LabBoost.ps1 -ServicePlan           # 服务项清单
.\app\LabBoost.ps1 -ExportOptProfile .\opt-profile.json
.\app\LabBoost.ps1 -ImportOptProfile .\opt-profile.json
.\app\LabBoost.ps1 -RestoreServiceBackup .\logs\service_backup_yyyyMMdd_HHmmss_*.json
.\app\LabBoost.ps1 -RestoreActivationBackup .\logs\activation_backup_yyyyMMdd_HHmmss_*.json
```

明确排除：禁用 Defender、强力卸载 Edge、Office 快速安装/强力卸载、破解或第三方激活。机房防护与教学组件不应被优化工具破坏，Office 应由学校统一部署。

### 激活状态与正规入口

`-ActivationStatus` 只读检测 Windows 激活状态、Office 安装与授权状态，只显示密钥末五位。`-OfficialActivation` 仅供用户自备合法授权，或学校官方 KMS 时手动输入；**工具无法核验授权来源，输入 YES 只是自证确认，填入第三方 KMS 仍会连接该主机**。不内置任何密钥、不预置第三方服务器、不保存输入的密钥；密钥作为 cscript 命令行参数传递，执行瞬间本机进程列表可能可见。每一步（装钥/设 KMS/激活）都校验输出，任一步未明确成功即中止；执行前备份原 KMS 主机/渠道，可用 `-RestoreActivationBackup` 还原 KMS 设置（不恢复已更换的密钥）。没有合法授权时请联系学校管理员，不要使用破解工具。

## 可靠性与安全改进（v4.3 阻断修复）

- **删除校验**：安装目录删除要求位于 Program Files/ProgramData/AppData 允许根下、拒绝通配符与重解析点穿透、核对无其他软件共用、共享厂商目录不整棵删，全程 `-LiteralPath`。
- **卸载串校验**：拒绝 rundll32/cmd/powershell/mshta 等解释器型卸载串；卸载器须位于该软件 InstallLocation 内或带有效签名。
- **白名单优先联合判定**：名称+发布者+安装路径联合判定，补齐 Ruijie/Seewo/iNode/eNSP/Packet Tracer/Docker/QEMU/WSL/Microsoft 365 等教学/认证/VM 保护；浏览器劫持域名正则收窄，学校 `nav.*.edu.cn` 不再误判，HKLM 策略需 `-ConfirmHighRisk`。
- **环境清理与选择绑定**：无选中目标整段跳过；编号点名只删点名软件。
- **备份 fail-closed**：运行前备份未完全成功时破坏性步骤跳过；`-Yes` 不再绕过该闸门，必须显式加独立开关 `-AllowContinueWithoutBackup` 才接受无备份继续。交互菜单 [C]/[R]/[3] 同样先查备份状态。备份带 `backup_manifest.json`（文件哈希/机器/未备份项清单）；恢复只恢复清单内哈希匹配的文件，恢复前先快照当前状态；注册表 `.reg` 导入是合并而非回滚。
- **配置 schema**：导入前完整校验类型/范围/正则/DNS/工具目录/扩展 ID，展示关键 diff 并确认。
- **BAT**：固定 PS5.1、标题与新开关转发、路径参数带引号、相对路径以脚本目录为基准、不信任预置环境变量参数。
- **全自动逐步隔离**：预检、备份、清理、镜像、校园网、安装、系统修复、优化、安全优化只检查、报告、体检分别记录成功/跳过/失败/未执行及原因；未执行计入退出码 `2`。
- **安装后复查**：下载重试/换源、代理传递、校园网认证识别、大小/文件头/ZIP 目录/签名/发布者/哈希校验；坏缓存隔离后重下；只有目标文件或命令真实存在才计成功。
- **版本适配**：Windows 10 跳过 Win11 专属右键项；旧系统在预检中明确警告。
- **日志不丢**：日志带日期与 PID，目录不可写时降级到桌面/临时目录；幽灵模式默认保留桌面副本，保存失败会取消自毁。

## 机房系统修复中心

覆盖校园网认证、DNS 测速与回退、代理残留、Hosts 劫持、网卡/IPv4/IPv6/MTU 状态、常用服务、时间同步/Windows Update 状态、桌面/任务栏/快捷方式、输入法/声音/显示缩放、文件关联、浏览器劫持、PATH、临时文件/磁盘、U 盘隐藏文件、证书与认证提示。每项先检测、再修复、后验证；高风险修复需 `-ConfirmHighRisk` 或交互确认。

驱动健康检查报告设备管理器异常、显卡/声卡/网卡状态；缺失的 VC++/.NET/WebView2 可自动补齐并复查。驱动只建议 Windows Update 或电脑/主板厂商官方来源，不安装第三方驱动包。

## 目录

```text
LabBoost\
├── LabBoost.ps1
├── Build-Portable.ps1
├── config.json
├── README.md
├── CHANGELOG.md
├── 一键启动-机房武装神器.bat
├── 全自动一键运行.bat
├── 幽灵模式-装完自动销毁.bat
├── 一键导出最简便携包.bat
├── modules\  Core/Reliability/MirrorDetect/NetworkOpt/SoftwareInstaller/
│             Diagnostics/SystemOpt/ComfortOpt/LabToolkit/BloatwarePurge/
│             DevProfiles/SystemRepair/SafeOptimize
├── tests\    Test-LabBoostStatic.ps1、static_validation.py
├── cache\    自动生成
├── logs\     自动生成：日志、备份、报告
└── dist\     Build-Portable 生成单文件版
```

## 局域网秒传

菜单 [6] 工具箱内启动：只共享桌面 `LabDrop_共享目录`（不再暴露整个桌面），URL 带随机 6 位 token 鉴权，上传上限 500MB、重名自动编号不覆盖，下载分块流式传输。token 只显示在本机控制台，勿转发给无关人员。

## 许可证与 CI

MIT License（见 `LICENSE`）。GitHub Actions（`.github/workflows/ci.yml`，windows-latest）用 Windows PowerShell 5.1 解析全部脚本、跑 `tests/Test-LabBoostStatic.ps1` 并构建单文件版再解析校验。

单文件版：

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-Portable.ps1
powershell -ExecutionPolicy Bypass -File .\dist\LabBoost-AllInOne.ps1 -DryRun
```

## 已知限制与实机测试

本版本已做静态验证，但**未在 Windows 实机验证**。请先在可还原的测试机运行 `-DryRun`，再测试：`-Auto`（不带 `-Yes`）、SafeOptimize 各入口、服务备份还原、管理员/标准用户、校园网认证前后、代理/PAC、慢速断网与坏缓存、360/2345 驱动保护、教学软件白名单、MEDIUM 跳过与确认清理、中文/空格路径、幽灵日志保留、单文件版与便携包导出、系统修复确认、驱动异常报告、运行库补齐、网络恢复、UAC 提权后参数传递、注册表备份完整性、局域网秒传 token、备份闸门开关。

静态测试：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\Test-LabBoostStatic.ps1
python .\tests\static_validation.py .
```


## v5.0.0 新功能

- 课程预设：`.\app\LabBoost.ps1 -CoursePreset cpp|java|python|web`（或开发环境菜单 6-9），执行前打印组件清单确认；cpp=w64devkit+VS Code C/C++ 配置（扩展需手动装 ms-vscode.cpptools，不假装已装），java=OpenJDK21+Maven+阿里云源，python=uv+清华源（解释器用 `uv python install 3.12`），web=Node22+npmmirror。
- 下机交作业打包：应急工具箱 [13]，选项目目录、学号/姓名/实验名（记住上次），排除 .git/node_modules/bin/obj/build/dist/__pycache__/.venv/.vs，按 `学号-姓名-实验名_yyyyMMdd.zip` 打到桌面，可同步 U 盘。
- 运行前后对比：终端汇总与 HTML 报告顶部展示清理空间/DNS 延迟/已装组件/修复异常，汇总末尾给出带真实备份路径的回滚命令与重试命令；HTML 支持状态筛选与一键复制命令（纯离线）。
- 残留修复：UAC 参数文件空格路径引号、[[WARN] 双括号；dev_uv/dev_openjdk21/dev_maven 不编造哈希，继续用官方 checksum 文件动态校验（official-dynamic），取不到 fail-closed。
