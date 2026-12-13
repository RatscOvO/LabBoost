#!/usr/bin/env python3
"""LabBoost 跨平台静态验证：文件、JSON、版本、BOM/CRLF、安全边界与粗粒度括号平衡。
支持仓库模式（默认，检查 .github/workflows/ci.yml）和便携包模式（--portable，不要求 CI 文件）。
"""
import argparse, json, re, sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass

ap = argparse.ArgumentParser(description=__doc__)
ap.add_argument("root", nargs="?", default=".", help="LabBoost 仓库根目录或便携包根目录")
ap.add_argument("--portable", action="store_true", help="便携包验证模式（不要求 .github/workflows/ci.yml）")
opts = ap.parse_args()
root = Path(opts.root).resolve()

required = [
    "启动-LabBoost.bat", "README.md", "LICENSE", "docs/CHANGELOG.md", "tools/Build-Portable.ps1",
    "shortcuts/全自动一键运行.bat", "shortcuts/幽灵模式-装完自动销毁.bat", "shortcuts/一键导出最简便携包.bat",
    "app/LabBoost.ps1", "app/config.json", "app/web/index.html",
    "app/modules/Core.ps1", "app/modules/Reliability.ps1", "app/modules/MirrorDetect.ps1",
    "app/modules/NetworkOpt.ps1", "app/modules/SoftwareInstaller.ps1", "app/modules/Diagnostics.ps1",
    "app/modules/SystemOpt.ps1", "app/modules/ComfortOpt.ps1", "app/modules/LabToolkit.ps1",
    "app/modules/BloatwarePurge.ps1", "app/modules/DevProfiles.ps1", "app/modules/SystemRepair.ps1",
    "app/modules/SafeOptimize.ps1", "app/modules/Nearby.ps1", "app/modules/WebUI.ps1",
    "tests/Test-LabBoostStatic.ps1", "tests/static_validation.py", "tests/Test-LabBoostUnit.ps1",
]
if not opts.portable:
    required.append(".github/workflows/ci.yml")

missing = [x for x in required if not (root / x).is_file()]
if missing:
    raise SystemExit("缺少必需文件：" + "、".join(missing))
config = json.loads((root / "app/config.json").read_text(encoding="utf-8"))
assert config["meta"]["version"] == "5.4.0"
assert config["settings"]["allowAutoPurgeMedium"] is False
assert config["settings"]["enablePrefetchPipeline"] is False
for path in root.rglob("*.ps1"):
    data=path.read_bytes()
    assert data.startswith(b"\xef\xbb\xbf"), f"{path} 缺少 UTF-8 BOM"
    assert b"\r\n" in data, f"{path} 不是 CRLF"
    text=data.decode("utf-8-sig")
    # 粗粒度检查：去掉单/双引号字符串与行注释后统计括号；不替代 PowerShell Parser。
    # 单文件构建会明文内嵌 HTML 和 JSON，先跳过这两段 here-string。
    text = re.sub(r"(?ms)^\s*\$(?:script:LabWebHtmlText|embeddedConfigJson) = @'\r?\n.*?^'@\r?$", "", text)
    # Ignore full-line comments before matching strings across module boundaries.
    text = re.sub(r"(?m)^[ \t]*#.*$", "", text)
    stripped=re.sub(r"'(?:''|[^'])*'", "''", text)
    stripped=re.sub(r'"(?:`"|[^"])*"', '""', stripped)
    stripped=re.sub(r"(?m)#.*$", "", stripped)
    for a,b in [("{","}"),("(",")"),("[","]")]:
        assert stripped.count(a)==stripped.count(b), f"{path} {a}{b} 数量不一致"

# v4.3 安全边界：不得出现破解/第三方激活、禁用 Defender、强卸 Edge 的实现入口。
all_ps = "\n".join(p.read_bytes().decode("utf-8-sig") for p in root.rglob("*.ps1"))
for forbidden in ["DisableAntiSpyware", "Set-MpPreference -Disable", "dControl", "kms.03k.org", "kms8.msguides.com", "HEU_KMS", "KMSpico"]:
    assert forbidden.lower() not in all_ps.lower(), f"发现被排除功能痕迹：{forbidden}"
safe = (root/"app/modules/SafeOptimize.ps1").read_bytes().decode("utf-8-sig")
for needle in ["Get-LabOptimizationCatalog", "Invoke-LabJunkCleanup", "Get-LabAppxInventory",
               "Get-LabServiceOptimizationPlan", "Get-LabActivationStatus", "Invoke-LabOfficialActivation",
               "ZyperWinOptimize", "未复制其代码", "不内置任何密钥"]:
    assert needle in safe, f"SafeOptimize 缺少：{needle}"
assert config["settings"]["appxCleanupRequireConfirm"] is True
assert config["settings"]["serviceOptimizationRequireConfirm"] is True

# v4.3 阻断修复静态断言（接线/闸门/白名单/信任锚存在性，不替代实机测试）
main = (root/"app/LabBoost.ps1").read_bytes().decode("utf-8-sig")
for needle in ["-ConfirmHighRisk", "-EnvironmentClean", "DryRun 只检查，不能与",
               "Invoke-LabSafeOptimizeCheck", "enableSafeOptimizeCheckInPipeline",
               "activationCheckInDryRun", "Confirm-FullPipeline"]:
    assert needle in main, f"主脚本缺少阻断修复接线：{needle}"
bloat = (root/"app/modules/BloatwarePurge.ps1").read_bytes().decode("utf-8-sig")
for needle in ["Test-LabSafeDeleteDirectory", "Get-LabSharedInstallLocationOwners",
               "拒绝执行解释器", "strongProtectedPatterns", "Remove-Item -LiteralPath $target"]:
    assert needle in bloat, f"BloatwarePurge 缺少：{needle}"
assert "nav\\." not in bloat.split("BrowserHijackDomainPattern")[1].splitlines()[0], "劫持正则仍含 nav. 通用子串"
core = (root/"app/modules/Core.ps1").read_bytes().decode("utf-8-sig")
assert "ExpectedPublisherPatterns" in core and "签名发布者不匹配" in core
soft = (root/"app/modules/SoftwareInstaller.ps1").read_bytes().decode("utf-8-sig")
for needle in ["Test-LabZipComponentTrust", "componentSha256", "Get-LabExpectedPublishers"]:
    assert needle in soft, f"SoftwareInstaller 缺少：{needle}"
rel = (root/"app/modules/Reliability.ps1").read_bytes().decode("utf-8-sig")
for needle in ["backup_manifest.json", "Get-LabConfigDiff", "notExecuted", "[switch]$ReadOnly"]:
    assert needle in rel, f"Reliability 缺少：{needle}"
assert 'Risk="黄"; Default=$false; Reversible="不可恢复' in safe, "垃圾清理未改黄项"
assert "Get-LabServiceWhitelist" in safe and "拒绝 Disabled" in safe
assert "工具无法核验授权来源" in safe and "Restore-LabActivationBackup" in safe
_hashes = config["settings"]["componentSha256"]
assert set(_hashes) == {"aria2","jetbrains_mono","snipaste","trafficmonitor","7zip","dev_uv","dev_w64devkit","dev_openjdk21","dev_maven"}
for _id in ["aria2","jetbrains_mono","snipaste","trafficmonitor","7zip","dev_w64devkit"]:
    assert len(_hashes[_id]) == 64 and all(c in "0123456789abcdef" for c in _hashes[_id]), f"{_id} 哈希未填入"
assert config["systemOptimizations"]["disable8dot3ShortNames"] is False
# v4.3.1 二阶段修复断言
assert "AllowContinueWithoutBackup" in main and "Test-LabBackupGate" in main and "IncludeSystemTemp" in main
assert "Get-LabItemsUnderRoot" in core and "Write-LabBadge" in core and "[OK]" in core
assert not any("Get-ChildItem" in _l and "-Recurse" in _l for _l in bloat.splitlines()), "BloatwarePurge 仍有穿透遍历"
toolkit = (root/"app/modules/LabToolkit.ps1").read_bytes().decode("utf-8-sig")
assert "token" in toolkit and "LabDrop_共享目录" in toolkit and "ReadAllBytes" not in toolkit
assert "& reg.exe export" in rel and "& reg.exe import" in rel
dev = (root/"app/modules/DevProfiles.ps1").read_bytes().decode("utf-8-sig")
assert "Get-LabDevExpectedSha256" in dev and "SHASUMS256" in dev and ".sha512" in dev
import re as _re
assert not _re.search(r"[\U0001F300-\U0001FAFF\u2600-\u27BF]", all_ps), "脚本仍含 Emoji"
assert "strongProtectedPatterns" in config["bloatwareRules"]
bat = (root/"启动-LabBoost.bat").read_bytes().decode("utf-8")
if not opts.portable:
    launchers = {p.name for p in root.iterdir() if p.suffix.lower() in {".bat", ".cmd", ".ps1"}}
    assert launchers == {"启动-LabBoost.bat"}, launchers
    assert (root / "studio/server.js").is_file()
    assert "choice /c 120" in bat and "--studio" in bat and "node.exe server.js" in bat
    assert bat.index('if not "%~1"=="" goto windows') < bat.index("choice /c") < bat.index("net session")
assert "title LabBoost - Windows 5.4" in bat and "WindowsPowerShell" in bat and "where pwsh" not in bat
assert "1223" in bat and "--confirm-high-risk" in bat and "--safe-optimize" in bat
assert bat.count('"-SelfDestruct"') == 1 and "%LABBOOST_ELEVATION_TOKEN%" not in bat.split(":check_admin")[0] and "labboost_args_" in bat
changelog = (root/"docs/CHANGELOG.md").read_text(encoding="utf-8")
assert "## 5.4.0" in changelog and "## 5.3.0" in changelog and "## 5.2.2" in changelog and "## 5.2.1" in changelog and "## 5.2.0" in changelog and "## 5.1.0" in changelog and "## 5.0.0" in changelog and "## 4.4.0" in changelog and "## 4.3.1" in changelog and "## 4.3.0" in changelog and "## 4.2.0" in changelog
readme = (root/"README.md").read_text(encoding="utf-8")
assert "v5.4.0" in readme and "v5.3.0" in readme and "v5.2.2" in readme and "不编造哈希" in readme and "AllowContinueWithoutBackup" in readme
# v4.4.0 断言
assert "CoursePreset" in main and "Invoke-LabCoursePreset" in dev and "coursePresets" in config
assert "Invoke-LabHomeworkPackager" in toolkit and "[[WARN]" not in toolkit
assert "Write-LabProgressBar" in core and "Get-LabRunSnapshot" in core
assert "data-status" in rel and "navigator.clipboard" in rel
assert "--course-preset" in bat and "--allow-continue-without-backup" in bat and "--include-system-temp" in bat
# v5.0.0 断言
assert "Invoke-PipelineSkip" in main and "Start-LabWebUI" in main and '"algo"' in main
assert any("if($CoursePreset)" in ln and "Get-FallbackMirrorContext" in ln for ln in main.splitlines())
webui = (root/"app/modules/WebUI.ps1").read_bytes().decode("utf-8-sig")
for needle in ["127.0.0.1", "X-LabBoost-Token", "HttpListener", "Invoke-LabLeaveClean", "Start-LabLanDrop", "LabDrop_共享目录"]:
    assert needle in webui, f"WebUI 缺少：{needle}"
assert "0.0.0.0" not in webui.split("Start-LabWebUI")[1], "Web 控制台不得监听全网卡"
html = (root/"app/web/index.html").read_text(encoding="utf-8")
assert "#F4F7FB" in html and "backdrop-filter" in html and "X-LabBoost-Token" in html
assert "http://" not in html.replace("http://127.0.0.1", "") and "https://" not in html, "前端不得引用外部资源"
assert "--cli" in bat and "app\\LabBoost.ps1" in bat

# v5.2.1 断言
for needle in ["Start-LabQueuedTasks", "web-task-status.json", "Test-LabProtectedProcess",
               "/api/mirrors/bench", "Invoke-LabMirrorBench", "LabProfile.zip",
               "Export-LabProfileCapsule", "Import-LabProfileCapsule", '"/text"', "LabLanTexts"]:
    assert needle in webui, f"WebUI v5.1 缺少：{needle}"
assert "foreach ($preset in $presets)" not in webui, "多选课程仍并发启动"
for needle in ["cubic-bezier(0.34,1.56,0.64,1)", "cmdBack", "taskCapsule", "themeSelect",
               "labboost-theme", "btnMirrorBench", "btnProfileExport", "lanTextInput"]:
    assert needle in html, f"前端 v5.1 缺少：{needle}"
assert "alert(" not in html and "confirm(" not in html.replace("confirmDialog", ""), "前端仍有原生弹窗"

# v5.2.1 断言
for needle in ["/api/network", "/api/scenarios", "/api/env", "queueCancel", "proxyMode", "mirrorSuiteApply", "scenarioApply"]:
    assert needle in webui, f"WebUI v5.2 缺少：{needle}"
for needle in ["LabDownloadCircuit", ".part", "speed-limit"]:
    assert needle in core, f"Core v5.2 缺少：{needle}"
assert "Invoke-LabMirrorSuite" in dev and "hf-mirror" in dev and "goproxy.cn" in dev
assert config["settings"]["proxyMode"] == "auto"

# v5.2.1 hotfix assertions
assert "Test-Connection" not in webui and "Win32_Processor" not in webui, "status 仍同步慢查询"
assert "PerformanceCounter" in webui and "Initialize-LabWebMetricsCache" in webui
assert "待测速" in webui and "Get-LabRegistryProxyInfo" in webui
assert "Invoke-LabMirrorBench -Config $Config" not in webui.split("function Get-LabNetworkInfo")[1].split("function Invoke-LabToolVersionProbe")[0], "network 首屏仍同步测速"
assert "AbortController" in html and "8000" in html and "请求超时" in html
assert "__labInitialStaggerDone" in html
for _bat in [root/"启动-LabBoost.bat"] + list((root/"shortcuts").glob("*.bat")):
    _data = _bat.read_bytes()
    assert b"\r\n" in _data and _data.replace(b"\r\n", b"").find(b"\n") == -1, f"{_bat} 不是纯 CRLF"
    for _line in _data.decode("utf-8").splitlines():
        _s = _line.strip().lower()
        if _s.startswith("rem ") or _s == "rem" or _s.startswith("::"):
            assert all(ord(c) < 128 for c in _line), f"{_bat} 注释含非 ASCII: {_line}"

# v5.2.2 稳定性、防误删与反馈一致性断言
assert "Get-LabPlainTextTail" in webui and "Get-LabSafeVsCodeSettings" in webui and "Get-LabArmPlanSummary" in webui
assert "Get-LabSelfDestructPlan" in toolkit and "Test-LabPathInGitWorkspace" in toolkit
assert 'rd /s /q "`$dp"' not in toolkit and 'rd /s /q "$dp"' not in toolkit, "自毁脚本不得对程序目录执行 rd /s /q"
assert "Get-LabSubjectAttributes" in core
assert "DN:CN=.NET;O=Microsoft Corporation" in soft
assert "jsBootNotice" in html and "apiViaXhr" in html and "eachNode" in html and "formatResultItems" in html and "formatHomeworkResult" in html
assert ".querySelectorAll(" not in html.replace("root.querySelectorAll(", "").replace("document.querySelector(", ""), "前端残留未封装的 querySelectorAll"
assert "NodeList" not in html

mode_label = "便携包模式" if opts.portable else "仓库模式"
print(f"LabBoost Python 静态验证通过（{mode_label}）")
