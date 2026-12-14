# Changelog

## 6.0 Preview 3.6.1

- USB 安全弹出受阻时，可对本次核实的普通窗口应用发出关闭请求，或单独确认强制结束。重新核对设备、PID、启动时间和路径，处理后再次请求弹出。
- 不自动结束应用或强制卸载磁盘。没有可核实的实时占用信息时保留手动排查提示。

## 6.0 Preview 3.6

- 新增虚拟机与磁盘。支持 VMware、VirtualBox 独立目录批量整理，同盘移动和跨盘校验复制。
- 增加 USB 磁盘识别和 Windows 安全弹出请求，遇到打开文件时重试一次。
- 共享池复用连接，大文件使用四路分块，增加近五秒速度和只读测速。仍按原分块校验和续传。

## 6.0 Preview 3.5

- 新增青柠手帐和场景记忆。保留原有时间场景和手动选择。
- 欢迎卡片与挂件联动连接状态、下载、暂停、公开分享、临时文件、共享文字和闲置时间。
- 下课检查汇总当前工作台的任务、SSH 会话、共享与队列，不读取独立的 Windows 工具箱进程。

## 6.0 Preview 3.4

- 共享池升级到四位数字配对，双方需同时升级。提供单次免码公开选项，临时文件和文字前移。
- 桌面启动增加作者姓名校验，连续两次失败退出并锁定一分钟。
- Windows 控制台显示步骤、运行时间、最近日志和静默时间。保留串行安装。

## 6.0 Preview 3.3

- 便携目录补回 Windows 工具箱的控制台、自动下载、检查和菜单。桌面版首页和侧栏提供入口。
- 保留 Preview 3.2 的队列、续传、共享文字、临时文件和增量另存。Windows 真机验证待完成。

## 6.0 Preview 3.1

- 新增 Electron 桌面端及 Windows x64 便携目录构建脚本。工作台支持随时间切换场景、选中设备和查看最近活动。
- 新增局域网共享池，支持自动发现、手动加入、多人发布、可选预缓存和校验后接力共享。
- 支持拖入普通文件和虚拟机文件夹，按需生成 ZIP64。Linux 虚拟机中的单个文件可以通过 SSH/SFTP 分享。
- 下载支持另存为、磁盘空间检查、进度、同会话暂停与续传及 SHA-256 校验。关闭客户端后不能续传。
- 增加多节点传输、ZIP64、文件偏移和 SFTP 集成测试。Windows 实机测试仍待完成。

## 5.4.0

- 新增同学互传。按所选网卡发现设备、手工连接、TLS 传输、接收确认、进度、取消与校验。收件箱和手机共享目录独立。
- 更新首页、三主题布局、移动端、命令面板和 CLI 快捷入口。增加捆绑软件检查与选中卸载，执行前按登记项指纹复核。
- 应用中心支持重新选择失败项。下载源排序降低 HTTP 错误源优先级，完整残片可通过已知 SHA256 验收。
- 更新目录包清单、单文件构建与隔离测试。

## 5.3.0

- 增加应用中心、PCL2 校验与启动、三套桌面方案、原值还原和可选的静默清理。
- 首页折叠高级工具，任务抽屉支持长队列滚动，保留前导零任务 ID。
- HTTP 回退下载改用单调计时与 256 KiB 缓冲区，减少每块读写的脚本调用。

## 5.2.2

- 实机复现并根治 Windows PowerShell 5.1 下 Web 控制台 `/api/status` 卡死：新增 `Get-LabPlainTextTail` 以共享只读流返回纯字符串数组，消除 PS 5.1 `Get-Content` 附带 `PSDrive`/`PSProvider` ETS 属性触发 `ConvertTo-Json -Depth 8` 序列化爆炸；同时并发化 `/api/env`、移除 `/api/processes` 同步 CIM 慢查询、将 `PerformanceCounter` 初始化移入后台线程并修复 `Stop-LabLanDrop` 误清监控缓存。
- Web 前端可靠性与旧浏览器兼容加固：添加默认可见静态脚本启动提示（核心绑定完成后隐藏）；彻底替换 `NodeList.forEach` 为 `eachNode` 循环；`api()` 支持无 `fetch` 时自动回退 `XMLHttpRequest` 并优化 403/超时/恢复提示；优先独立初始化全部本地交互再异步拉取接口；优化重度模糊与滚动条抖动。
- P0 防误删个人文件：重构 `Get-LabSelfDestructPlan` / `Invoke-LabSelfDestruct`，默认拒绝 Git 工作区、受保护根目录、单文件混合工作目录与重解析点/链接；取消 `rd /s /q` 整目录递归删除，改为包文件清单逐项删除 + 仅删除空目录（不带 `/s`），确保 `app\LabProfile.zip`、用户作业、无关 `README.md` 完好保留；日志备份失败时 fail-closed 中止；Web 一键武装确认弹窗动态展示当前配置将执行的项目。
- P1 反馈与校验一致：`Invoke-LabLeaveClean` 对齐 `.crdownload/.tmp/.part` 文案、校验外部命令退出码与执行后复查、失败绝不记整体 Success，前端 `reportResult` 完整渲染顶层 `items` 逐项明细；作业打包与 U 盘复制结果分离反馈，失败时高亮提醒桌面路径；配置胶囊（Web 与 CLI）改为白名单安全字段与安全模板扩展名导出；`Get-LabSubjectAttributes` + `Test-LabExpectedPublisher` 严格校验证书 X.500 DN 字段（拒绝 `Microsoft Corporation Demo` 等组织名伪造）；环境探测超时/异常绝不显示“已就绪”；对齐 `proxies`、`circuit`、`rateBps` 与“探测中/未知”状态展示。
- 测试与 CI 加固：`tests/static_validation.py` 新增 `--portable` 便携包校验模式并将通过提示移至末尾；`tests/Test-LabBoostStatic.ps1` 修复双引号 `$CoursePreset`/`$Cli` 展开为空串漏洞并增加反例检查；新增 `tests/Test-LabBoostUnit.ps1` 隔离单元测试并接入 GitHub Actions CI。

## 5.2.1

- 热修真机 P0：所有 .bat 的 rem/:: 注释改为纯英文 ASCII 且纯 CRLF，修复 cmd.exe 截断中文注释报错。
- 热修 Web 转圈：/api/status 禁同步 Test-Connection/Win32_Processor，CPU 用 PerformanceCounter NextValue，内存/网络连通性后台 Runspace 快照（5 秒/20 秒），只读缓存秒返；/api/network 无测速缓存秒返待测速列表+注册表代理，不同步测速/扫端口；前端 api() 8 秒 AbortController 超时提示，首屏先 status 再错峰 scenarios/network。

## 5.2.0

- 弹性下载引擎：多源测速排序、熔断、.part Range 续传、低速看门狗、分级重试、校验失败切源；代理感知与死代理清理、Web 代理模式切换。
- 镜像全家桶一键切换/还原（pip/npm/GitHub/Go/Rust/Maven/Conda/HF，winget 明确跳过）；任务队列动态追加/取消排队；场景预设预览/导出导入 .labpreset.json；环境探测徽章；LAN 多文件批量上传进度速率。
- UI：Hero 横幅呼吸灯、骨架屏、SVG 空状态、面积图 Tooltip、网络链路与下载状态可视化。零 CDN、PS5.1 兼容，未实机验证。

## 5.1.0

- 必修：Web 多选课程单任务队列串行 + 状态文件/`/api/status` 实时日志；killPort 受保护白名单拒绝强杀；手机 LAN 页双向文件 + `/text` 文字剪贴板（内存 20 条，Token）。
- 新增：`/api/mirrors/bench` 镜像测速雷达与一键应用；U 盘配置胶囊 LabProfile.zip 导出/导入（无密钥）。
- UI：液态玻璃 mesh 渐变/双层高光/弹簧曲线、Toast+自定义确认、Ctrl+K 命令面板、三主题、悬浮任务胶囊。

## 5.0.0

大版本：本地 Web 控制台 + 单入口目录重构（静态验证通过，未在 Windows 实机验证）：

- 修复流水线跳过步骤（-NoPurge/关闭 GitHub Hosts/系统修复/安全优化检查）未递增进度、备份闸门时进度补满 16/16。
- -CoursePreset 入口镜像检测失败回退 Get-FallbackMirrorContext；新增 algo 算法竞赛预设。
- 目录重构：根目录仅启动-LabBoost.bat/README/LICENSE（及 .github/tests），程序归 app/，快捷入口 shortcuts/，构建 tools/，文档 docs/；相对路径、便携打包、静态测试、CI 同步。
- 新增 app/modules/WebUI.ps1 + app/web/index.html：HttpListener 仅 127.0.0.1 随机端口 + 高熵 Token，写 API 校验 Token+POST，零 CDN；亮色毛玻璃 Bento 五页（仪表盘/课程商店/下机收尾/局域网秒传2.0/进程端口雷达与还原时光机）。
- 双击默认 Web 控制台，-Cli 进 TUI，-Auto/-Yes/-SelfDestruct 不变；Leave-Clean 支持 DryRun 预览且不删作业。

## 4.4.0

残留修复 + 课程预设 + 交作业打包 + 对比卡片/UI 升级（静态验证通过，未在 Windows 实机验证）：

- UAC 提权参数文件路径显式加引号，用户名含空格不再截断；bat 白名单确认含 --allow-continue-without-backup/--include-system-temp（v4.3.1 已有，Gemini 误报），新增 --course-preset。
- dev_uv/dev_openjdk21/dev_maven 哈希保持为空不编造，config 新增 componentChecksumModes 标注 official-dynamic，继续官方 .sha256/Adoptium/Apache .sha512 动态校验，取不到 fail-closed。
- [[WARN] 双括号修复；Release ZIP 排除 .github/.gitignore/tests。
- 课程预设 -CoursePreset cpp/java/python/web + 开发菜单 6-9，清单确认后复用现有组件。
- 下机交作业打包器（工具箱 [13]）：记住学号姓名、排除构建目录、桌面 ZIP、U 盘同步。
- 运行前后对比摘要（终端+HTML）、流水线进度条、Banner/菜单边框对齐与快捷键高亮、汇总回滚/重试命令、HTML 筛选+复制按钮。

## 4.3.1

二阶段审查修复 + UI 改造（静态验证通过，未在 Windows 实机验证）：

- P0 UAC 提权：bat 不再依赖环境变量跨提权传递（提权进程不继承父进程环境），改用 %TEMP% 临时参数文件（令牌+参数两行）经 ArgumentList 传入，校验后即删；UAC 取消时清理。
- P0 注册表备份/恢复：`reg.exe export/import` 改为 `& reg.exe` 直接调用，含空格键名（如 Internet Settings）不再被 Start-Process ArgumentList 拆碎，备份不再恒为 Partial。
- P0 下载信任：7-Zip 官方包无签名，钉死 24.09 + 内置 SHA256（winget 清单核对），哈希清空时拒绝执行；aria2/JetBrains Mono/Snipaste（钉死 2.11.3 官方归档）/TrafficMonitor 的 componentSha256 已填入经 winget/Homebrew 官方清单核对的哈希（上游未自行发布 checksum，不编造哈希）。DevProfiles 接入校验：uv 官方 .sha256、Node 官方 SHASUMS256、JDK Adoptium .sha256.txt、Maven Apache .sha512、w64devkit 钉死 v2.12.0 内置哈希；取不到哈希 fail-closed 拒绝执行。
- P1 bat 删除重复 -SelfDestruct；幽灵模式跳过 pause 并 cd TEMP，避免锁目录/自删竞态。
- P1 备份闸门拆分：-Yes 不再绕过备份 fail-closed，新增独立开关 -AllowContinueWithoutBackup；交互菜单 [C]/[R]/[3] 先查备份状态。
- P1 BloatwarePurge 改用 Core 公共非穿透遍历 Get-LabItemsUnderRoot（不跟随 junction），野文件夹先校验删除范围再杀进程。
- P1 局域网秒传：随机 6 位 token 鉴权、只共享 LabDrop_共享目录、上传 500MB 上限+重名编号、FileStream 分块下载。
- P2 disable8dot3 默认关闭（systemOptimizations.disable8dot3ShortNames=false，避免老教学软件 8.3 短名问题）；-JunkCleanup -Yes 非交互默认跳过系统 Temp，-IncludeSystemTemp 才包含。
- 新增 MIT LICENSE 与 GitHub Actions CI（windows-latest，PS5.1 解析+静态测试+单文件构建解析）。
- UI：去 Emoji，改 [OK]/[WARN]/[ERR]/[SKIP]/[>>] 徽章；ANSI VT 真彩开启失败回退 ConsoleColor；菜单分组卡片化；HTML 报告浅色 KPI 卡片+details 折叠+失败重试命令。零依赖、PS5.1 兼容。


## 4.3.0

- 修复 v4.2 审查报告 14 项阻断问题：安装目录删除范围/通配符/重解析点/共用目录校验；卸载串解释器拒绝与签名/位置校验；ZIP 组件钉版本且无配置 SHA256/内含 exe 签名+发布者时拒绝自动执行（不编造哈希）；签名校验强制发布者匹配。
- DryRun 全局闸门：与导出/导入/恢复等写模式组合直接拒绝，字符串参数计入主模式互斥，覆盖已有文件需确认。
- 服务备份还原白名单化（仅原 8 项，拒绝 Disabled/未知/重复，逐项清单确认，`-Yes` 不绕过）。
- `-Auto` 打印破坏清单并确认；`-Yes` 只跳过流水线确认，MEDIUM 需 `-IncludeMedium`、高风险需 `-ConfirmHighRisk`；环境清理与选中目标绑定，无目标整段跳过。
- 白名单优先与名称+发布者+路径联合判定，补教学/认证/VM 英文名保护，收窄浏览器劫持域名正则，HKLM 策略需确认。
- SafeOptimize 真正接线全自动/DryRun 只检查；退出码计未执行步骤；DryRun 镜像检测改显式只读标记；优化档案导入真正生效（黄项逐项确认）。
- 备份失败 fail-closed；备份清单与恢复哈希/机器校验、恢复前快照；网络备份机器标识与新鲜度校验。
- BAT 修复提权双跑、路径参数、固定 Windows PowerShell 5.1、标题与新开关转发、不信任预置环境变量参数。
- 垃圾清理改黄项，根目录白名单与 containment/reparse 防护，系统 Temp 单独确认，年龄限制 1-90 天。
- 激活逐步校验输出、原 KMS 备份与还原入口、文案诚实化（工具无法核验授权来源）。
- 配置完整 schema 校验与导入 diff 确认；删除死配置，SafeMode 同步禁用环境清理。
- 全部版本号统一 v4.3.0。未在 Windows 实机验证，推 GitHub 前需在可还原机房机器实测。

## 4.2.0

- 新增 SafeOptimize 安全优化中心：绿/黄/红风险分级、Appx 清单与候选卸载、垃圾清理、服务计划与备份还原、优化档案导入导出、Windows/Office 激活状态检测与自备合法授权/学校 KMS 正规入口；明确排除破解激活、禁用 Defender、强卸 Edge 与 Office 强力卸载。
- LabBoost 新增 SafeOptimize 相关开关与菜单 Z 项，README 增加安全优化章节，便携包模块清单加入 SafeOptimize。
- config.json 版本升 4.2.0 并新增安全优化相关 settings 键。
- 已知问题（4.3.0 已修复）：SafeOptimize 未接线流水线/DryRun、BAT 标题与开关未更新、CHANGELOG 缺 4.2 条目等，详见审查报告。

## 4.1.0

- 全自动流水线逐步隔离，逐项记录成功/跳过/失败/未执行及原因，失败不再阻断后续功能。
- 新增 DryRun 只检查、运行前预检、备份/恢复、配置导入导出、诊断报告、失败重试中心、日志打包与缓存 SHA256 清单。
- 流氓清理改为克制默认：自动仅 HIGH，MEDIUM 需确认；多轮清理后复查并输出残留清单。
- 下载与安装增加代理/校园网认证处理、坏缓存隔离、签名/哈希/ZIP 校验与安装后复查。
- 新增机房系统修复中心与驱动/运行库健康检查；驱动不使用第三方驱动包。
- 校园网修复增加认证劫持、代理、Hosts、DNS 回退、网卡状态与修复前后对比。
- 补齐 Build-Portable.ps1 与一键导出最简便携包.bat；便携包缺文件时明确失败。
- 修复 BAT 参数传递、未知参数与退出码；统一退出码 0/2/1。
- 增加静态测试脚本。

## 4.0.0

- 原始版本：流氓清理、软件/开发环境安装、网络与系统优化、工具箱与幽灵模式。
