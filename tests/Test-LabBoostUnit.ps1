# LabBoost 隔离单元测试（Windows PowerShell 5.1 / 7 兼容）
# 仅在系统 TEMP 独立临时目录执行，绝不修改用户个人目录、桌面或系统设置。
[CmdletBinding()]
param([string]$RootDir = "")
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RootDir)) {
    $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
    $RootDir = Split-Path -Parent $scriptDir
}

$appDir = Join-Path $RootDir "app"
. (Join-Path $appDir "modules\Core.ps1")
. (Join-Path $appDir "modules\Reliability.ps1")
. (Join-Path $appDir "modules\SoftwareInstaller.ps1")
. (Join-Path $appDir "modules\LabToolkit.ps1")
. (Join-Path $appDir "modules\Nearby.ps1")
. (Join-Path $appDir "modules\WebUI.ps1")

. (Join-Path $appDir "modules\ComfortOpt.ps1")
. (Join-Path $appDir "modules\BloatwarePurge.ps1")
$passed = 0
$failed = 0
function Invoke-UnitTest {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:passed++
        Write-Host "  [PASS] $Name" -ForegroundColor Green
    } catch {
        $script:failed++
        Write-Host "  [FAIL] $Name : $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Assert-True {
    param([bool]$Cond, [string]$Msg)
    if (-not $Cond) { throw $Msg }
}

$tempBase = Join-Path ([System.IO.Path]::GetTempPath()) ("labboost_unit_" + [guid]::NewGuid().ToString("N").Substring(0, 10))
New-Item -ItemType Directory -Path $tempBase -Force | Out-Null

function New-MockPortableDir {
    param([string]$Dest)
    New-Item -ItemType Directory -Path (Join-Path $Dest "app\modules") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Dest "app\web") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Dest "app\logs") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Dest "docs") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Dest "shortcuts") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Dest "tools") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $Dest "启动-LabBoost.bat"), "@echo off`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "app\LabBoost.ps1"), "# LabBoost`r`n", (New-Object System.Text.UTF8Encoding($true)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "app\config.json"), '{"meta":{"version":"5.2.2"}}', (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "app\web\index.html"), "<html></html>", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "app\modules\Core.ps1"), "# Core`r`n", (New-Object System.Text.UTF8Encoding($true)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "docs\CHANGELOG.md"), "# Changelog`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "README.md"), "# LabBoost v5.2.2`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText((Join-Path $Dest "app\logs\labboost_20261212_000000_1.log"), "log line`r`n", (New-Object System.Text.UTF8Encoding($false)))
}

try {
    Write-Host "=== LabBoost 隔离单元测试（PS $($PSVersionTable.PSVersion)）==="

    Invoke-UnitTest "应用中心 28 项可批量入队，重复选择只执行一次" {
        $apps = @(Get-LabStoreApps)
        Assert-True ($apps.Count -eq 28 -and @($apps.id | Sort-Object -Unique).Count -eq 28) "应用数量或 ID 不唯一"
        $body = @{ action="storeInstall"; ids=@($apps.id); confirm=$true; launch=$false }
        $batch = @(New-LabQuickTasks $body $true)
        Assert-True ($batch.Count -eq 28 -and -not ($batch.args -contains "-OpenPcl")) "批量任务不能自动打开软件"
        $body.ids = @("pcl","pcl")
        $batch = @(New-LabQuickTasks $body $false)
        Assert-True ($batch.Count -eq 1) "未去重"
        $body.ids = @("pcl"); $body.launch = $true
        $one = @(New-LabQuickTasks $body $false)
        Assert-True (($one[0].args -join " ") -eq "-StoreApp pcl -Yes -OpenPcl") "PCL2 独立启动参数有误"
    }
    Invoke-UnitTest "无确认、伪造 ID、缺少安装器与清理误触均拒绝" {
        foreach ($body in @(
            @{ action="storeInstall"; confirm="false"; ids=@("pcl"); launch=$false },
            @{ action="storeInstall"; confirm=$true; ids=@("pcl -Auto"); launch=$false },
            @{ action="storeInstall"; confirm=$true; ids=@("pcl","kart"); launch=$false },
            @{ action="storeInstall"; confirm=$true; ids=@("osu"); launch=$true },
            @{ action="desktopPlan"; confirm=$true; style="restore"; clean=$true },
            @{ action="desktopPlan"; confirm=$true; style="clean"; clean=$false }
        )) {
            $rejected = $false
            try { $null = New-LabQuickTasks $body $false } catch { $rejected = $true }
            Assert-True $rejected "不应放行 $($body | ConvertTo-Json -Compress)"
        }
    }
    Invoke-UnitTest "三套桌面方案还原键一致，轻快模式降低特效" {
        $glass = @(Get-LabStylePlan glass)
        $lite = @(Get-LabStylePlan lite)
        $night = @(Get-LabStylePlan night)
        Assert-True ($lite.Count -eq 14 -and ($glass.name -join ",") -eq ($lite.name -join ",") -and ($glass.name -join ",") -eq ($night.name -join ",")) "原值备份键集合不一致"
        Assert-True ($night[0].value -eq 0 -and $glass[0].value -eq 1 -and $lite[2].value -eq 0) "主题值错误"
        $body = @{ action="desktopPlan"; confirm=$true; style="glass"; clean=$false }
        Assert-True (@(New-LabQuickTasks $body $true).Count -eq 1) "不应默认卸载"
        $body.clean=$true
        $q=@(New-LabQuickTasks $body $true)
        Assert-True ($q.Count -eq 2 -and $q[1].args[1] -eq "clean") "未生成独立清理任务"
    }
    Invoke-UnitTest "自动清理必须同时匹配产品与厂商且保留受保护软件" {
        $rules = (Get-Content -LiteralPath (Join-Path $appDir "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json).bloatwareRules
        $item = @{ DisplayName="2345好压"; Publisher="上海二三四五"; InstallLocation="C:\Program Files\HaoZip" }
        Assert-True (Test-LabQuickTarget $item $rules) "漏识别已知产品"
        $item.Publisher="Unknown"
        Assert-True (-not (Test-LabQuickTarget $item $rules)) "错误厂商"
        $item.Publisher="2345"; $item.DisplayName="2345好压 教学版"
        Assert-True (-not (Test-LabQuickTarget $item $rules)) "宽泛产品匹配"
        $item.DisplayName="2345好压"; $item.InstallLocation="C:\VMware"
        Assert-True (-not (Test-LabQuickTarget $item $rules)) "未保留强保护项"
        $item.QuietUninstallString='"C:\Program Files\foo\uninstall.exe" /S & other'
        Assert-True ($null -eq (Get-LabQuietRemoval $item)) "异常卸载串未被拒绝"
    }
    Invoke-UnitTest "备份失败后禁止进入卸载" {
        function Test-IsAdministrator { return $true }
        function New-LabPreRunBackup { return @{ Status="Partial" } }
        $blocked = $false
        try { Invoke-LabQuickRemoval @{settings=@{}} $tempBase } catch { $blocked=$_.Exception.Message -like "备份未成功*" }
        Assert-True $blocked "备份不完整时没有中止"
    }

    Invoke-UnitTest "同学互传使用真实子网掩码，拒绝自身、跨网段及广播" {
        Initialize-LabPeerType
        Assert-True ([LabNearby]::OnLink("10.1.2.50","255.255.254.0","10.1.3.80")) "/23 同子网识别错误"
        foreach ($ip in @("10.1.2.50","10.1.2.128","10.1.2.127","10.1.2.0","10.1.3.80")) {
            Assert-True (-not [LabNearby]::OnLink("10.1.2.50","255.255.255.128",$ip)) "不应接受 $ip"
        }
    }
    Invoke-UnitTest "连接证书每次重新生成，私钥可用" {
        $a=New-LabPeerCertificate
        $b=New-LabPeerCertificate
        try { Assert-True ($a.PublicKey.Key.get_KeySize() -eq 2048 -and $b.PublicKey.Key.get_KeySize() -eq 2048 -and $a.HasPrivateKey -and $b.HasPrivateKey -and $a.Thumbprint -ne $b.Thumbprint) "互传证书无效" }
        finally { $a.Dispose(); $b.Dispose() }
    }
    Invoke-UnitTest "互传保留正常名称，拒绝路径穿越、设备名与备用数据流" {
        Initialize-LabPeerType
        Assert-True ([LabNearby]::CheckedName("路由 实训.hcl") -eq "路由 实训.hcl") "中文名损坏"
        foreach ($name in @("..","nul.txt","a/b","..\x","x:evil","COM1","test.",("a"+[char]0x202e+"txt"))) {
            $bad = $false
            try { $null=[LabNearby]::CheckedName($name) } catch { $bad=$true }
            Assert-True $bad "未拒绝 $name"
        }
    }
    Invoke-UnitTest "清理选择仅包含已确认的登记项摘要，参数变化后旧摘要失效" {
        $item = @{DisplayName="Test";Publisher="A";PSPath="key";QuietUninstallString="one"}
        $first=Get-LabRemovalKey $item
        $item.QuietUninstallString="two"
        Assert-True ($first -ne (Get-LabRemovalKey $item)) "变更未识别"
        $q=New-LabRemovalTask @{ids=@($first,$first);confirm=$true}
        Assert-True ($q.args[3] -ceq $first) "选择参数不正确"
        foreach ($body in @(@{ids=@($first);confirm="true"},@{ids=@("abc -Auto");confirm=$true},@{ids=@();confirm=$true})) {
            $blocked=$false
            try { $null=New-LabRemovalTask $body } catch { $blocked=$true }
            Assert-True $blocked "不应放行清理请求"
        }
    }
    Invoke-UnitTest "完整下载残片仅在哈希匹配时离线恢复" {
        function Update-LabDownloadState { param($Fields) }
        function Get-LabEffectiveDownloadProxy { throw "不应联网" }
        $out = Join-Path $tempBase "resume.dat"
        [IO.File]::WriteAllText("$out.part","LabBoost local cache")
        $sha = (Get-FileHash -LiteralPath "$out.part" -Algorithm SHA256).Hash
        $wrong=Invoke-LabDownload -Urls @() -OutFile $out -ExpectedSha256 ("0"*64) -MinSizeBytes 4
        Assert-True (-not $wrong -and -not (Test-Path -LiteralPath $out)) "错误残片被接受"
        $ok=Invoke-LabDownload -Urls @() -OutFile $out -ExpectedSha256 $sha -MinSizeBytes 4
        Assert-True ($ok -and (Get-FileHash -LiteralPath $out).Hash -eq $sha) "没有恢复完整残片"
    }


    Invoke-UnitTest "全角字符和零宽间隔仅用于发现，防护软件不参与自动清理" {
        $rules=(Get-Content -LiteralPath (Join-Path $appDir "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json).bloatwareRules
        $obfuscated="３ ６"+[char]0x200b+"０画报"
        Assert-True ((Get-LabBundleSignal $obfuscated) -eq "360 系列") "漏掉变体品牌"
        foreach ($name in @("360安全卫士","360杀毒","360安全卫士 企业版","360全景照片",$obfuscated,"360画报 教学版")) {
            $item=@{DisplayName=$name;Publisher="北京奇虎科技有限公司"}
            Assert-True (-not (Test-LabQuickTarget $item $rules)) "误匹配 $name"
        }
        $item=@{DisplayName="360画报";Publisher="北京奇虎科技有限公司"}
        Assert-True (Test-LabQuickTarget $item $rules) "标准名称未识别"
    }
    Invoke-UnitTest "一键清理仅处理预览中选择且未发生变化的项目" {
        $rules=(Get-Content -LiteralPath (Join-Path $appDir "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json).bloatwareRules
        $source=@{DisplayName="360画报";Publisher="北京奇虎科技有限公司";PSPath="synthetic";InstallLocation="C:\Demo"}
        $plan=New-LabRemovalTask @{confirm=$true;ids=@((Get-LabRemovalKey $source))}
        $seen=[System.Collections.ArrayList]::new()
        function Test-IsAdministrator { return $true }
        function New-LabPreRunBackup { return @{Status="Success"} }
        function Get-LabRunClues {}
        function Get-LabBundleClues {}
        function Get-LabRemovalPreview {}
        function Test-Path { param($LiteralPath) return ($LiteralPath -like "HKLM:\SOFTWARE\Microsoft\*") }
        function Get-ItemProperty { param($Path) $source; @{DisplayName="360压缩";Publisher="北京奇虎科技有限公司";PSPath="other"} }
        function Get-LabQuietRemoval { param($item) @{file=$item.DisplayName;params=@()} }
        function Start-Process {
            param($FilePath,$ArgumentList,[switch]$PassThru)
            [void]$seen.Add($FilePath)
            $mock=[pscustomobject]@{ExitCode=0}
            $mock | Add-Member ScriptMethod WaitForExit { return $true }
            return $mock
        }
        Invoke-LabQuickRemoval -Config @{settings=@{};bloatwareRules=$rules} -RootDir $tempBase -RemovalKeys $plan.args[3]
        Assert-True ($seen.Count -eq 1 -and $seen[0] -eq "360画报") "清理越界"
        $source.DisplayVersion="changed"
        $stopped=$false
        try { Invoke-LabQuickRemoval -Config @{settings=@{};bloatwareRules=$rules} -RootDir $tempBase -RemovalKeys $plan.args[3] } catch { $stopped=$true }
        Assert-True ($stopped -and $seen.Count -eq 1) "旧选择未失效"
    }

    # 1. P0 自毁防误删：保留 app\LabProfile.zip、docs 下个人作业、无关 README.md
    Invoke-UnitTest "P0 自毁安全计划与模拟执行：保留 LabProfile.zip、docs 个人文件与无关 README" {
        $dir = Join-Path $tempBase "case_personal"
        New-MockPortableDir -Dest $dir
        [System.IO.File]::WriteAllText((Join-Path $dir "app\LabProfile.zip"), "USER_CAPSULE_DATA")
        [System.IO.File]::WriteAllText((Join-Path $dir "docs\我的实验报告.docx"), "USER_HOMEWORK")
        [System.IO.File]::WriteAllText((Join-Path $dir "README.md"), "My personal notes without tool name")
        [System.IO.File]::WriteAllText((Join-Path $dir "app\logs\my_notes.txt"), "KEEP_ME")
        $desktopSim = Join-Path $tempBase "desktop_sim"
        New-Item -ItemType Directory -Path $desktopSim -Force | Out-Null

        $res = Invoke-LabSelfDestruct -RootDir $dir -KeepLog $true -SimulateExecutor -DesktopDirOverride $desktopSim
        Assert-True ([bool]$res.Executed) "模拟执行应成功完成"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $dir "app\LabBoost.ps1"))) "已知程序文件 app\LabBoost.ps1 应被删除"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $dir "docs\CHANGELOG.md"))) "已知程序文件 docs\CHANGELOG.md 应被删除"
        Assert-True (Test-Path -LiteralPath (Join-Path $dir "app\LabProfile.zip")) "app\LabProfile.zip 必须完好保留"
        Assert-True (Test-Path -LiteralPath (Join-Path $dir "docs\我的实验报告.docx")) "docs 下个人文件必须完好保留"
        Assert-True (Test-Path -LiteralPath (Join-Path $dir "README.md")) "不含 LabBoost 特征的无关 README.md 必须保留"
        Assert-True (Test-Path -LiteralPath (Join-Path $dir "app\logs\my_notes.txt")) "app\logs 下非 LabBoost 文件必须保留"
        Assert-True (Test-Path -LiteralPath $dir) "含保留文件时外层目录绝不能被删除"
    }

    # 2. P0 自毁防误删：纯净便携包完全清理
    Invoke-UnitTest "P0 自毁安全计划与模拟执行：纯净便携包无个人文件时可干净清空" {
        $dir = Join-Path $tempBase "case_clean"
        New-MockPortableDir -Dest $dir
        $res = Invoke-LabSelfDestruct -RootDir $dir -KeepLog $false -SimulateExecutor
        Assert-True ([bool]$res.Executed) "纯净包模拟执行应成功"
        Assert-True (-not (Test-Path -LiteralPath $dir)) "纯净包清空后空目录应被移除"
    }

    # 3. P0 自毁防误删：拒绝 Git 工作区
    Invoke-UnitTest "P0 自毁默认拒绝 Git 工作区（含 .git）" {
        $dir = Join-Path $tempBase "case_git"
        New-MockPortableDir -Dest $dir
        New-Item -ItemType Directory -Path (Join-Path $dir ".git") -Force | Out-Null
        $plan = Get-LabSelfDestructPlan -RootDir $dir
        Assert-True (-not $plan.Allowed) "Git 工作区必须被拒绝"
        Assert-True ($plan.RefusalReason -match 'Git') "拒绝原因应明确指出 Git 工作区"
    }

    # 4. P0 自毁防误删：拒绝单文件混合目录
    Invoke-UnitTest "P0 自毁默认拒绝单文件便携版混合工作目录" {
        $dir = Join-Path $tempBase "case_singlefile"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $dir "LabBoost-AllInOne.ps1"), "# single file")
        [System.IO.File]::WriteAllText((Join-Path $dir "important.pdf"), "user file")
        $plan = Get-LabSelfDestructPlan -RootDir $dir
        Assert-True (-not $plan.Allowed) "单文件混合目录必须被拒绝"
    }

    # 5. P0 自毁防误删：拒绝含符号链接/Junction 目录
    Invoke-UnitTest "P0 自毁默认拒绝含 Junction 重解析点的目录" {
        $dir = Join-Path $tempBase "case_link"
        $extTarget = Join-Path $tempBase "external_user_data"
        New-MockPortableDir -Dest $dir
        New-Item -ItemType Directory -Path $extTarget -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $extTarget "secret.txt"), "DO_NOT_DELETE")
        $junc = Join-Path $dir "docs\linked_folder"
        & cmd.exe /c "mklink /J `"$junc`" `"$extTarget`"" 2>$null | Out-Null
        if (Test-Path -LiteralPath $junc) {
            $plan = Get-LabSelfDestructPlan -RootDir $dir
            Assert-True (-not $plan.Allowed) "含重解析点的目录必须被拒绝"
            Assert-True (Test-Path -LiteralPath (Join-Path $extTarget "secret.txt")) "链接目标文件绝不可受影响"
            & cmd.exe /c "rmdir `"$junc`"" 2>$null | Out-Null
        }
    }

    # 6. P0 自毁防误删：日志备份失败 fail-closed 中止
    Invoke-UnitTest "P0 自毁日志备份失败时 fail-closed 中止，不删除任何文件" {
        $dir = Join-Path $tempBase "case_backup_fail"
        New-MockPortableDir -Dest $dir
        $missingDesktop = Join-Path $tempBase "non_existent_desktop_dir"
        $res = Invoke-LabSelfDestruct -RootDir $dir -KeepLog $true -SimulateExecutor -DesktopDirOverride $missingDesktop
        Assert-True ($res -eq $false) "备份目标不可用时必须返回 false 中止"
        Assert-True (Test-Path -LiteralPath (Join-Path $dir "app\LabBoost.ps1")) "中止后程序文件不应被删除"
    }

    # 7. P1 .NET 8 与微软发布者严格 DN 字段校验（正例 + 反例）
    Invoke-UnitTest "P1 .NET 8 发布者 DN 严格匹配并拒绝 Microsoft Corporation Demo 伪造后缀" {
        $pats = Get-LabExpectedPublishers -Id "dotnet8_desktop"
        Assert-True (Test-LabExpectedPublisher -Subject 'CN=.NET, O=Microsoft Corporation, L=Redmond, S=Washington, C=US' -ExpectedPublisherPatterns $pats) "真实 .NET 8 证书应通过"
        Assert-True (Test-LabExpectedPublisher -Subject 'CN=".NET", O="Microsoft Corporation", L=Redmond, S=Washington, C=US' -ExpectedPublisherPatterns $pats) "带引号真实证书应通过"
        Assert-True (Test-LabExpectedPublisher -Subject 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US' -ExpectedPublisherPatterns $pats) "真实微软证书应通过"
        Assert-True (-not (Test-LabExpectedPublisher -Subject 'CN=.NET, O=Microsoft Corporation Demo, L=Redmond, S=Washington, C=US' -ExpectedPublisherPatterns $pats)) "Microsoft Corporation Demo 必须被拒绝"
        Assert-True (-not (Test-LabExpectedPublisher -Subject 'CN=Fake .NET, O=Microsoft Corporation, C=US' -ExpectedPublisherPatterns $pats)) "Fake .NET 必须被拒绝"
        Assert-True (-not (Test-LabExpectedPublisher -Subject 'CN=Evil, O=Evil Corp, OU="CN=.NET, O=Microsoft Corporation", C=US' -ExpectedPublisherPatterns $pats)) "OU 注入伪造 DN 必须被拒绝"
        Assert-True (-not (Test-LabExpectedPublisher -Subject 'CN=.NET, O=Evil Corp, O=Microsoft Corporation, C=US' -ExpectedPublisherPatterns $pats)) "重复 O 字段必须被拒绝"
    }

    # 8. P1 Leave-Clean DryRun 零写入 + 名称扩展名一致 + 失败不记 Success
    Invoke-UnitTest "P1 Leave-Clean DryRun 零删除且失败项绝不返回整体 Success" {
        $lcDir = Join-Path $tempBase "case_leave"
        $dlDir = Join-Path $lcDir "Downloads"
        $recentDir = Join-Path $lcDir "Recent"
        New-Item -ItemType Directory -Path $dlDir, $recentDir -Force | Out-Null
        $partFile = Join-Path $dlDir "abc.part"
        $keepFile = Join-Path $dlDir "my_homework.zip"
        $badJson = Join-Path $lcDir "storage.json"
        [System.IO.File]::WriteAllText($partFile, "tmp")
        [System.IO.File]::WriteAllText($keepFile, "important")
        [System.IO.File]::WriteAllText($badJson, "{ broken json windowsState")

        $dry = Invoke-LabLeaveClean -DryRun -SkipExternalTools -RecentDirOverride $recentDir -PsHistoryOverride (Join-Path $lcDir "nohist.txt") -VsCodeStorageOverride $badJson -DownloadsDirOverride $dlDir
        Assert-True ([bool]$dry.ok -and [bool]$dry.dryRun) "DryRun 应成功"
        Assert-True (Test-Path -LiteralPath $partFile) "DryRun 绝不能删除 .part 文件"
        Assert-True (Test-Path -LiteralPath $keepFile) "DryRun 绝不能删除正常文件"
        $dlItem = @($dry.items | Where-Object { $_.target -eq $dlDir }) | Select-Object -First 1
        Assert-True ($null -ne $dlItem -and $dlItem.name -match '\.part') "预览名称必须包含 .part 与实际扩展名列表一致"

        # 真实清理：badJson 解析失败导致 1 项失败，整体 ok 必须为 false，且不得删除正常 zip
        $run = Invoke-LabLeaveClean -SkipExternalTools -RecentDirOverride $recentDir -PsHistoryOverride (Join-Path $lcDir "nohist.txt") -VsCodeStorageOverride $badJson -DownloadsDirOverride $dlDir
        Assert-True (-not [bool]$run.ok) "含失败项时 Leave-Clean 不得返回 ok=true"
        Assert-True (-not (Test-Path -LiteralPath $partFile)) "临时 .part 痕迹应被清理"
        Assert-True (Test-Path -LiteralPath $keepFile) "用户正常 zip 作业必须完好保留"
    }

    # 9. P1 作业打包与 U 盘同步分离反馈
    Invoke-UnitTest "P1 作业打包与 U 盘同步结果分离，U 盘失败时仍返回桌面路径与告警" {
        $hwSrc = Join-Path $tempBase "hw_src"
        $hwOut = Join-Path $tempBase "hw_out"
        New-Item -ItemType Directory -Path $hwSrc, $hwOut -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $hwSrc "main.cpp"), "int main(){return 0;}")
        $missingUsb = Join-Path $tempBase "missing_usb_drive"

        $hwRes = Invoke-LabHomeworkPackager -SourceDir $hwSrc -OutputDir $hwOut -StudentId "2026001" -Name "测试" -Experiment "Exp1" -SyncUsb -NonInteractive -ReturnDetails -UsbRootOverride $missingUsb
        Assert-True ([bool]$hwRes.PackageOk) "桌面打包应成功"
        Assert-True (Test-Path -LiteralPath $hwRes.ZipPath -PathType Leaf) "桌面 ZIP 应实际生成"
        Assert-True ($hwRes.UsbStatus -eq "failed") "U 盘目标不存在时 UsbStatus 应为 failed"
        Assert-True ($hwRes.UsbMessage.Contains($hwRes.ZipPath)) "U 盘失败提示必须包含桌面 ZIP 路径"
    }

    # 10. P1 配置胶囊白名单过滤敏感项
    Invoke-UnitTest "P1 配置胶囊白名单过滤 VS Code 敏感项与非白名单模板" {
        $capDir = Join-Path $tempBase "case_capsule"
        $usbSim = Join-Path $capDir "usb"
        $tplDir = Join-Path $capDir "AlgoTemplates"
        New-Item -ItemType Directory -Path $usbSim, $tplDir -Force | Out-Null
        $settingsFile = Join-Path $capDir "settings.json"
        $settingsContent = @'
{
  // comment allowed
  "editor.fontSize": 15,
  "workbench.colorTheme": "Default Light+",
  "http.proxy": "http://user:supersecret@127.0.0.1:7890",
  "ai.apiKey": "sk-secret-123456",
  "unknown.customSetting": "should_skip"
}
'@
        [System.IO.File]::WriteAllText($settingsFile, $settingsContent, (New-Object System.Text.UTF8Encoding($false)))
        [System.IO.File]::WriteAllText((Join-Path $tplDir "template.cpp"), "// ok")
        [System.IO.File]::WriteAllText((Join-Path $tplDir "api_secret.txt"), "LEAK")
        [System.IO.File]::WriteAllText((Join-Path $tplDir "binary.exe"), "MZ")

        $expRes = Export-LabProfileCapsule -Body @{ usbPath = $usbSim; confirm = $true } -SettingsPathOverride $settingsFile -TemplateRootsOverride @($tplDir) -SkipExternalCommands
        Assert-True ([bool]$expRes.ok) "配置胶囊导出应成功"
        $zipPath = Join-Path $usbSim "LabProfile.zip"
        Assert-True (Test-Path -LiteralPath $zipPath -PathType Leaf) "应生成 LabProfile.zip"

        $verifyDir = Join-Path $capDir "verify"
        Expand-Archive -LiteralPath $zipPath -DestinationPath $verifyDir -Force
        $exportedSettings = [System.IO.File]::ReadAllText((Join-Path $verifyDir "vscode\settings.json"), [System.Text.Encoding]::UTF8)
        Assert-True ($exportedSettings -match 'editor\.fontSize') "白名单字段 editor.fontSize 应保留"
        Assert-True ($exportedSettings -notmatch 'supersecret|sk-secret|http\.proxy|unknown\.customSetting') "敏感项与非白名单项绝不可导出"
        Assert-True (Test-Path -LiteralPath (Join-Path $verifyDir "templates\AlgoTemplates\template.cpp")) "白名单模板 .cpp 应保留"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $verifyDir "templates\AlgoTemplates\api_secret.txt"))) "含 secret 名称文件必须跳过"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $verifyDir "templates\AlgoTemplates\binary.exe"))) "非白名单扩展名 .exe 必须跳过"
    }

    # 11. P0 PS 5.1 日志序列化防爆炸
    Invoke-UnitTest "P0 Get-LabPlainTextTail 返回纯字符串数组，PS 5.1 ConvertTo-Json -Depth 8 无 ETS 膨胀" {
        $logFile = Join-Path $tempBase "sample.log"
        [System.IO.File]::WriteAllText($logFile, "lineA`r`nlineB`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $lines = @(Get-LabPlainTextTail -Path $logFile -TailLines 60)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $json = (@{ logTail = $lines } | ConvertTo-Json -Depth 8 -Compress)
        $sw.Stop()
        Assert-True ($json -eq '{"logTail":["lineA","lineB"]}') "JSON 应为纯字符串数组，实际：$json"
        Assert-True ($sw.ElapsedMilliseconds -lt 500) "序列化耗时应极短（<500ms），实际：$($sw.ElapsedMilliseconds)ms"
    }

    # 12. P1 工具版本探测失败/超时绝不返回 ready=true
    Invoke-UnitTest "P1 工具版本探测失败或超时不得标记 ready=true" {
        $failBat = Join-Path $tempBase "fail_tool.cmd"
        [System.IO.File]::WriteAllText($failBat, "@echo off`r`nexit /b 1`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $rFail = Invoke-LabToolVersionProbe -Candidates @($failBat) -VersionArgs @("--version") -TimeoutMs 1500
        Assert-True (-not [bool]$rFail.ready -and $rFail.state -eq "error") "非 0 退出码工具不得标为 ready"

        $slowBat = Join-Path $tempBase "slow_tool.cmd"
        [System.IO.File]::WriteAllText($slowBat, "@echo off`r`nping -n 4 127.0.0.1 >nul`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $rTimeout = Invoke-LabToolVersionProbe -Candidates @($slowBat) -VersionArgs @("--version") -TimeoutMs 400
        Assert-True (-not [bool]$rTimeout.ready -and $rTimeout.state -eq "timeout") "超时工具不得标为 ready"
    }

    Write-Host ""
    Write-Host "单元测试汇总：$passed 通过，$failed 失败。"
    if ($failed -gt 0) { exit 1 }
    exit 0
} finally {
    if (Test-Path -LiteralPath $tempBase) {
        Remove-Item -LiteralPath $tempBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}
