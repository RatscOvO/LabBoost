# LabBoost v4.1 — 学校机房可靠性与系统修复版

LabBoost 面向中国学校实训机房：校园网认证/代理/DNS、流氓软件残留、运行库与开发环境、常见系统异常。v4.1 的重点不是堆功能，而是**先检查、克制修改、逐步隔离、安装后复查、失败可定位、可备份恢复**。

> 设计理念参考了公开项目 Win11Debloat、Sophia Script、lab-setup 的克制、配置导入导出、可恢复、模块化、版本适配、DryRun、校验和与失败退出码思路；未复制其代码。

## 先只检查（推荐第一次使用）

```powershell
powershell -ExecutionPolicy Bypass -File .\LabBoost.ps1 -DryRun
```

DryRun 只做预检、流氓扫描、镜像检测、缓存完整性、驱动/运行库与体检，并导出报告；不会删除软件、安装组件或修改系统。发现问题时退出码为 `2`。

## 常用入口

- `一键启动-机房武装神器.bat`：交互菜单；全自动前需确认。
- `全自动一键运行.bat`：安全全自动，默认只清理 HIGH 流氓项。
- `幽灵模式-装完自动销毁.bat`：完成后自毁；默认先把日志/报告复制到桌面。
- `一键导出最简便携包.bat`：导出完整程序包；缺文件会明确失败，不生成残缺包。

```powershell
.\LabBoost.ps1 -Auto                 # 安全全自动
.\LabBoost.ps1 -Auto -Yes            # 已确认 MEDIUM 与需确认修复
.\LabBoost.ps1 -SafeMode -Auto       # 更克制：不删 MEDIUM、不启用 IFEO
.\LabBoost.ps1 -SystemRepair         # 机房系统修复中心
.\LabBoost.ps1 -CheckCache           # 缓存大小/文件头/ZIP/签名/SHA256 检查
.\LabBoost.ps1 -RetryCenter          # 查看失败项并按类别重试
.\LabBoost.ps1 -ExportReport         # 导出 TXT/JSON/HTML 诊断报告
.\LabBoost.ps1 -ExportConfig .\my-config.json
.\LabBoost.ps1 -ImportConfig .\my-config.json
.\LabBoost.ps1 -RestoreBackup .\logs\backup_yyyyMMdd_HHmmss_PID
```

退出码：`0` 成功；`2` 部分失败、仍有残留或只检查发现问题；`1` 模块/配置等致命错误。

## v4.1 可靠性改进

- **全自动逐步隔离**：预检、备份、清理、镜像、校园网、安装、系统修复、优化、报告、体检分别记录成功/跳过/失败/未执行及原因；一步异常不阻断后续步骤。
- **流氓清理多轮复查**：默认自动只清 HIGH；MEDIUM 需确认。清理后复查软件、服务、任务、自启、进程、目录、快捷方式、浏览器策略与 COM 右键，生成残留清单和可能原因。
- **教学白名单优先保护**：极域、红蜘蛛、锐捷、Dr.COM、虚拟机、Office/WPS、开发工具等受保护；已知流氓换皮名称不会借宽泛白名单隐藏。
- **安装后复查**：下载重试/换源、代理传递、校园网认证识别、大小/文件头/ZIP 目录/签名校验；坏缓存隔离后重下；只有目标文件或命令真实存在才计成功。
- **缓存校验和**：`-CheckCache` 计算 SHA256 并维护 `cache\cache_manifest.json`；后续发现哈希变化会报告。
- **配置导入导出**：导入前校验结构并备份原 `config.json`。
- **备份与恢复**：运行前保存配置、Hosts、DNS/网络、卸载/自启/代理注册表快照；可用 `-RestoreBackup` 恢复。注册表导入需显式 `-RestoreRegistry`。
- **版本适配**：Windows 10 跳过 Win11 专属右键项；旧系统在预检中明确警告。
- **日志不丢**：日志带日期与 PID，目录不可写时降级到桌面/临时目录；幽灵模式默认保留桌面副本，保存失败会取消自毁。

## 机房系统修复中心

覆盖校园网认证、DNS 测速与回退、代理残留、Hosts 劫持、网卡/IPv4/IPv6/MTU 状态、常用服务、时间同步/Windows Update 状态、桌面/任务栏/快捷方式、输入法/声音/显示缩放、文件关联、浏览器劫持、PATH、临时文件/磁盘、U 盘隐藏文件、证书与认证提示。每项先检测、再修复、后验证；高风险修复需确认或可回滚，不盲目重置系统。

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
│             DevProfiles/SystemRepair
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

本版本已做静态验证，但**未在 Windows 实机验证**。请先在可还原的测试机运行 `-DryRun`，再测试：管理员/标准用户、校园网认证前后、代理/PAC、慢速断网与坏缓存、360/2345 驱动保护、教学软件白名单、MEDIUM 跳过与确认清理、中文/空格路径、幽灵日志保留、单文件版与便携包导出、系统修复确认、驱动异常报告、运行库补齐、网络恢复。

静态测试：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\Test-LabBoostStatic.ps1
python .\tests\static_validation.py .
```
