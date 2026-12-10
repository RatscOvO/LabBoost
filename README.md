# LabBoost v4.3 — 学校机房可靠性、系统修复与安全优化版

LabBoost 面向中国学校实训机房：校园网认证/代理/DNS、流氓软件残留、运行库与开发环境、常见系统异常。v4.3 的重点是修复 v4.2 审查报告的 14 项阻断问题：**删除/卸载/下载信任闸门、DryRun 全局闸门、确认拆分、白名单优先、备份 fail-closed**。

> 设计理念参考了公开项目 Win11Debloat、Sophia Script、lab-setup 的克制、配置导入导出、可恢复、模块化、版本适配、DryRun、校验和与失败退出码思路；未复制其代码。
>
> v4.2 借鉴 ZyperWin++（https://github.com/ZyperWave/ZyperWinOptimize）的优化项说明、框选检查、配置导入导出、Appx 管理与垃圾清理进度等功能思路。该仓库未发现 LICENSE 文件，因此未复制其代码，相关功能均以 PowerShell 5.1 自行实现。

## 先只检查（推荐第一次使用）

```powershell
powershell -ExecutionPolicy Bypass -File .\LabBoost.ps1 -DryRun
```

DryRun 不改系统设置、不删除软件、不安装组件；但仍会写日志/诊断报告，并做镜像与校园网探测请求。DryRun 与导出/导入/恢复等写模式组合会直接拒绝（退出码 `1`）。发现问题时退出码为 `2`。

## 常用入口

- `一键启动-机房武装神器.bat`：交互菜单；固定 Windows PowerShell 5.1，提权取消与提权后失败严格区分，不会把流水线跑两遍。
- `全自动一键运行.bat`：全自动，先打印破坏清单并要求确认（传 `--yes` 才跳过该确认）。
- `幽灵模式-装完自动销毁.bat`：确认文案涵盖流水线范围与自毁；完成后自毁，默认先把日志/报告复制到桌面。
- `一键导出最简便携包.bat`：导出完整程序包；缺文件会明确失败，不生成残缺包。

```powershell
.\LabBoost.ps1 -Auto                    # 打印破坏清单，确认后执行
.\LabBoost.ps1 -Auto -Yes               # 跳过流水线确认（不含 MEDIUM/高风险授权）
.\LabBoost.ps1 -Auto -Yes -IncludeMedium        # 另行确认 MEDIUM 清理
.\LabBoost.ps1 -Auto -Yes -ConfirmHighRisk      # 另行确认高风险修复（失效代理/Hosts/HKLM 策略等）
.\LabBoost.ps1 -Auto -Yes -EnvironmentClean     # 无 HIGH 命中时也做环境残留清理
.\LabBoost.ps1 -SafeMode -Auto          # 更克制：不删 MEDIUM、不启用 IFEO、不做环境清理
.\LabBoost.ps1 -SystemRepair            # 机房系统修复中心
.\LabBoost.ps1 -CheckCache              # 缓存大小/文件头/ZIP/签名/发布者/SHA256 检查
.\LabBoost.ps1 -RetryCenter             # 查看失败项并按类别重试
.\LabBoost.ps1 -ExportReport            # 导出 TXT/JSON/HTML 诊断报告
.\LabBoost.ps1 -ExportConfig .\my-config.json
.\LabBoost.ps1 -ImportConfig .\my-config.json   # schema 校验 + 关键 diff 确认
.\LabBoost.ps1 -RestoreBackup .\logs\backup_yyyyMMdd_HHmmss_PID
```

退出码：`0` 成功；`2` 部分失败、仍有残留、只检查发现问题或有预期步骤未执行；`1` 模块/配置/参数组合等致命错误。

## 下载信任（重要）

- 签名类安装包（VC++/ .NET / WebView2 / VS Code / 7-Zip / Git / Everything）除 Authenticode 有效外，还强制校验签名发布者与期望名单匹配。
- ZIP 类组件（aria2、JetBrains Mono、Snipaste、TrafficMonitor）已钉死版本。**本仓库未内置无法联网核实的 SHA256，也不编造哈希。** 自动执行/安装/启动/入 PATH 前必须满足其一：
  1. 在 `config.json` 的 `settings.componentSha256.<组件id>` 填入从官方渠道核对的该版本 ZIP 的 SHA256；或
  2. 解压出的内含 exe 带有效签名且发布者匹配（字体包无 exe，只能走哈希）。
- 两者都不满足时，组件只下载不执行，并明确提示补哈希；第三方 GitHub 代理只作传输，信任锚是哈希/签名。预置的 aria2c 同样要过信任校验才激活。

## v4.2 安全优化中心（v4.3 已接线）

优化项绿/黄/红风险分级与说明、优化配置导入导出、Appx 清单与候选卸载（需确认，不删预置包；部分应用未必能在 Microsoft Store 重装）、过期临时文件清理（黄项，根目录白名单+containment/reparse 防护，系统 Temp 单独确认）、服务项清单与改为手动（先备份启动类型；还原只允许原 8 项白名单、拒绝 Disabled/未知项、逐项显示当前→目标且 `-Yes` 不绕过清单确认）。

全自动与 DryRun 会真正执行安全优化与授权状态只检查（受 `enableSafeOptimizeCheckInPipeline` 控制；DryRun 激活检测受 `activationCheckInDryRun` 控制），不自动卸载 Appx、不自动改服务、不自动清垃圾。优化档案导入会保存选择并真正执行：绿项直接检查，黄项逐项确认。

```powershell
.\LabBoost.ps1 -SafeOptimize          # 安全优化只检查
.\LabBoost.ps1 -AppxInventory         # Appx 清单
.\LabBoost.ps1 -JunkCleanup           # 垃圾清理（黄项，需确认；系统 Temp 另行确认）
.\LabBoost.ps1 -ServicePlan           # 服务项清单
.\LabBoost.ps1 -ExportOptProfile .\opt-profile.json
.\LabBoost.ps1 -ImportOptProfile .\opt-profile.json
.\LabBoost.ps1 -RestoreServiceBackup .\logs\service_backup_yyyyMMdd_HHmmss_*.json
.\LabBoost.ps1 -RestoreActivationBackup .\logs\activation_backup_yyyyMMdd_HHmmss_*.json
```

明确排除：禁用 Defender、强力卸载 Edge、Office 快速安装/强力卸载、破解或第三方激活。机房防护与教学组件不应被优化工具破坏，Office 应由学校统一部署。

### 激活状态与正规入口

`-ActivationStatus` 只读检测 Windows 激活状态、Office 安装与授权状态，只显示密钥末五位。`-OfficialActivation` 仅供用户自备合法授权，或学校官方 KMS 时手动输入；**工具无法核验授权来源，输入 YES 只是自证确认，填入第三方 KMS 仍会连接该主机**。不内置任何密钥、不预置第三方服务器、不保存输入的密钥；密钥作为 cscript 命令行参数传递，执行瞬间本机进程列表可能可见。每一步（装钥/设 KMS/激活）都校验输出，任一步未明确成功即中止；执行前备份原 KMS 主机/渠道，可用 `-RestoreActivationBackup` 还原 KMS 设置（不恢复已更换的密钥）。没有合法授权时请联系学校管理员，不要使用破解工具。

## 可靠性与安全改进（v4.3 阻断修复）

- **删除校验**：安装目录删除要求位于 Program Files/ProgramData/AppData 允许根下、拒绝通配符与重解析点穿透、核对无其他软件共用、共享厂商目录不整棵删，全程 `-LiteralPath`。
- **卸载串校验**：拒绝 rundll32/cmd/powershell/mshta 等解释器型卸载串；卸载器须位于该软件 InstallLocation 内或带有效签名。
- **白名单优先联合判定**：名称+发布者+安装路径联合判定，补齐 Ruijie/Seewo/iNode/eNSP/Packet Tracer/Docker/QEMU/WSL/Microsoft 365 等教学/认证/VM 保护；浏览器劫持域名正则收窄，学校 `nav.*.edu.cn` 不再误判，HKLM 策略需 `-ConfirmHighRisk`。
- **环境清理与选择绑定**：无选中目标整段跳过；编号点名只删点名软件。
- **备份 fail-closed**：运行前备份未完全成功且未用 `-Yes` 接受风险时，破坏性步骤跳过。备份带 `backup_manifest.json`（文件哈希/机器/未备份项清单）；恢复只恢复清单内哈希匹配的文件，恢复前先快照当前状态；注册表 `.reg` 导入是合并而非回滚。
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

单文件版：

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-Portable.ps1
powershell -ExecutionPolicy Bypass -File .\dist\LabBoost-AllInOne.ps1 -DryRun
```

## 已知限制与实机测试

本版本已做静态验证，但**未在 Windows 实机验证**。请先在可还原的测试机运行 `-DryRun`，再测试：`-Auto`（不带 `-Yes`）、SafeOptimize 各入口、服务备份还原、管理员/标准用户、校园网认证前后、代理/PAC、慢速断网与坏缓存、360/2345 驱动保护、教学软件白名单、MEDIUM 跳过与确认清理、中文/空格路径、幽灵日志保留、单文件版与便携包导出、系统修复确认、驱动异常报告、运行库补齐、网络恢复、ZIP 组件补哈希后安装。

静态测试：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\Test-LabBoostStatic.ps1
python .\tests\static_validation.py .
```
