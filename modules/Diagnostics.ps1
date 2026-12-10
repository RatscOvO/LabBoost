# ==============================================================================
# LabBoost Diagnostics Module - 机房硬件X光体检、缺库红绿灯评分、宽带测速与下课清痕迹
# ==============================================================================

function Test-DotNet8DesktopInstalled {
    try {
        $dotnetExe = Get-Command "dotnet.exe" -ErrorAction SilentlyContinue
        if (-not $dotnetExe -and (Test-Path "C:\Program Files\dotnet\dotnet.exe")) {
            $dotnetExe = Get-Item "C:\Program Files\dotnet\dotnet.exe"
        }
        if ($dotnetExe) {
            $p = if ($dotnetExe.Source) { $dotnetExe.Source } else { $dotnetExe.FullName }
            $list = (& $p --list-runtimes 2>$null) -join "`n"
            if ($list -match 'Microsoft\.WindowsDesktop\.App\s+8\.') {
                return $true
            }
        }
        $sharedDir = "C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App"
        if (Test-Path $sharedDir) {
            $v8 = Get-ChildItem -Path $sharedDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "8.*" }
            if ($v8) { return $true }
        }
    } catch {}
    return $false
}

function Test-WebView2Installed {
    $regPaths = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
        "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
        "HKCU:\Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
    )
    foreach ($rp in $regPaths) {
        try {
            $v = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
            if ($v -and $v.pv -and $v.pv -ne "0.0.0.0") {
                return $true
            }
        } catch {}
    }
    return $false
}

function Test-VcRedistX86Installed {
    try {
        $paths = @(
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86",
            "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x86"
        )
        foreach ($p in $paths) {
            $reg = Get-ItemProperty -Path $p -ErrorAction SilentlyContinue
            if ($reg -and $reg.Installed -eq 1 -and $reg.Major -ge 14 -and $reg.Minor -ge 30) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Test-JetBrainsMonoInstalled {
    $fontDirs = @(
        "$env:SystemRoot\Fonts",
        "$env:LOCALAPPDATA\Microsoft\Windows\Fonts"
    )
    foreach ($d in $fontDirs) {
        if (Test-Path $d) {
            $f = Get-ChildItem -Path $d -Filter "*JetBrainsMono*" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { return $true }
        }
    }
    return $false
}

function Test-LabRestoreCardProtection {
    $hits = [System.Collections.Generic.List[string]]::new()
    $rules = @(
        @{ Label = "Deep Freeze / 冰点还原"; Pattern = '(?i)(Deep\s*Freeze|DFServ|DeepFrz|FrzState|冰点)' },
        @{ Label = "影子系统 (ShadowDefender)"; Pattern = '(?i)(ShadowDefender|SDServ|Diskpt|影子系统)' },
        @{ Label = "云机房/桌面云虚拟磁盘"; Pattern = '(?i)(vdesktop|噢易|Oeasy|锐捷云桌面|RGVDI|RG-Class|ClassManager|还原卡)' }
    )

    try {
        $svcs = Get-CimInstance Win32_Service -ErrorAction SilentlyContinue
        foreach ($sv in $svcs) {
            $txt = "$($sv.Name) $($sv.DisplayName) $($sv.PathName)"
            foreach ($r in $rules) {
                if ($txt -match $r.Pattern -and ($hits -notcontains $r.Label)) {
                    $hits.Add($r.Label)
                }
            }
        }
    } catch {}

    try {
        $drvs = Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue
        foreach ($dr in $drvs) {
            $txt = "$($dr.Name) $($dr.DisplayName) $($dr.PathName)"
            foreach ($r in $rules) {
                if ($txt -match $r.Pattern -and ($hits -notcontains $r.Label)) {
                    $hits.Add($r.Label)
                }
            }
        }
    } catch {}

    try {
        foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
            $txt = "$($p.ProcessName)"
            foreach ($r in $rules) {
                if ($txt -match $r.Pattern -and ($hits -notcontains $r.Label)) {
                    $hits.Add($r.Label)
                }
            }
        }
    } catch {}

    return [PSCustomObject]@{
        Detected = ($hits.Count -gt 0)
        Matches  = $hits.ToArray()
    }
}

function Get-ProgressBarText {
    param(
        [double]$Percent,
        [int]$Width = 20
    )
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $filled = [int][math]::Round(($Percent / 100.0) * $Width)
    $empty = $Width - $filled
    return ("█" * $filled) + ("░" * $empty)
}

function Show-LabMachineAudit {
    param(
        $Config
    )

    Write-LabLog "机房电脑 X 光全维度体检 & 缺失组件红绿灯扫描" "STEP"

    # 1. 硬件摸底
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $gpu = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -First 1
    $cDrive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction SilentlyContinue

    $diskMedia = "未知"
    try {
        $physDisks = Get-PhysicalDisk -ErrorAction SilentlyContinue
        if ($physDisks) {
            $types = @($physDisks | ForEach-Object { $_.MediaType } | Sort-Object -Unique)
            $diskMedia = $types -join " / "
        }
    } catch {}

    $adapter = Get-PrimaryNetworkAdapter
    $nicInfo = "未检测到联网物理网卡"
    if ($adapter) {
        $ipObj = Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
        $ipStr = if ($ipObj) { $ipObj.IPAddress } else { "未知IP" }
        $nicInfo = "$($adapter.Name) ($($adapter.LinkSpeed) | IP: $ipStr)"
    }

    $totalMemGB = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { 0 }
    $freeMemGB = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 1) } else { 0 }
    $usedMemPct = if ($totalMemGB -gt 0) { [math]::Round((($totalMemGB - $freeMemGB) / $totalMemGB) * 100, 0) } else { 0 }

    $cTotalGB = if ($cDrive) { [math]::Round($cDrive.Size / 1GB, 1) } else { 0 }
    $cFreeGB = if ($cDrive) { [math]::Round($cDrive.FreeSpace / 1GB, 1) } else { 0 }
    $cUsedPct = if ($cTotalGB -gt 0) { [math]::Round((($cTotalGB - $cFreeGB) / $cTotalGB) * 100, 0) } else { 0 }

    Write-Host ""
    Write-Host "  [硬件配置摸底]" -ForegroundColor Yellow
    if ($cpu) {
        Write-Host "    处理器   : " -ForegroundColor DarkGray -NoNewline
        Write-Host "$($cpu.Name.Trim()) ($($cpu.NumberOfCores)核/$($cpu.NumberOfLogicalProcessors)线程)" -ForegroundColor White
    }
    Write-Host "    运行内存 : " -ForegroundColor DarkGray -NoNewline
    $memColor = if ($usedMemPct -ge 85) { "Red" } elseif ($usedMemPct -ge 65) { "Yellow" } else { "Green" }
    Write-Host "$(Get-ProgressBarText -Percent $usedMemPct -Width 16) " -ForegroundColor $memColor -NoNewline
    Write-Host "已用 ${usedMemPct}% (可用 ${freeMemGB} GB / 共 ${totalMemGB} GB)" -ForegroundColor White

    Write-Host "    C 盘空间 : " -ForegroundColor DarkGray -NoNewline
    $diskColor = if ($cFreeGB -lt 10) { "Red" } elseif ($cFreeGB -lt 25) { "Yellow" } else { "Green" }
    Write-Host "$(Get-ProgressBarText -Percent $cUsedPct -Width 16) " -ForegroundColor $diskColor -NoNewline
    Write-Host "剩余 ${cFreeGB} GB / 共 ${cTotalGB} GB (磁盘介质: $diskMedia)" -ForegroundColor White

    if ($gpu) {
        Write-Host "    图形显卡 : " -ForegroundColor DarkGray -NoNewline
        Write-Host "$($gpu.Name)" -ForegroundColor White
    }
    Write-Host "    当前网络 : " -ForegroundColor DarkGray -NoNewline
    Write-Host "$nicInfo" -ForegroundColor Cyan

    # 还原卡/冰点保护状态探测预警
    $restoreInfo = Test-LabRestoreCardProtection
    Write-Host "    还原保护 : " -ForegroundColor DarkGray -NoNewline
    if ($restoreInfo.Detected) {
        $hitStr = $restoreInfo.Matches -join " / "
        Write-Host "[WARN] 检出重启还原特征 [$hitStr]" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  ┌──────────────────────────────────────────────────────────────────────┐" -ForegroundColor Yellow
        Write-Host "  │ [WARN] 检测到本机可能开启重启还原保护！请勿将重要代码仅留在桌面/C盘，      │" -ForegroundColor Yellow
        Write-Host "  │   建议配合工具箱【代码防丢自动热备份】实时同步至 U 盘或非还原盘！     │" -ForegroundColor Yellow
        Write-Host "  └──────────────────────────────────────────────────────────────────────┘" -ForegroundColor Yellow
    } else {
        Write-Host "未检出常见冰点/影子还原驱动 (仍建议下课及时备份代码)" -ForegroundColor Green
    }

    # 2. 缺失底层组件与舒适度红绿灯体检
    $toolsDir = if ($Config -and $Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }

    $darkReg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -ErrorAction SilentlyContinue
    $isDark = ($darkReg -and $darkReg.AppsUseLightTheme -eq 0)

    $clipReg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Clipboard" -ErrorAction SilentlyContinue
    $hasClipHist = ($clipReg -and $clipReg.EnableClipboardHistory -eq 1)

    $fsReg = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -ErrorAction SilentlyContinue
    $hasLongPath = ($fsReg -and $fsReg.LongPathsEnabled -eq 1)

    $advReg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -ErrorAction SilentlyContinue
    $showExt = ($advReg -and $advReg.HideFileExt -eq 0)

    $checks = @(
        @{ Name = "VC++ 2015-2022 (x64)";    Type = "底层库"; Ok = (Test-VcRedistInstalled) }
        @{ Name = "VC++ 2015-2022 (x86)";    Type = "底层库"; Ok = (Test-VcRedistX86Installed) }
        @{ Name = ".NET 8 Desktop Runtime";  Type = "底层库"; Ok = (Test-DotNet8DesktopInstalled) }
        @{ Name = "Edge WebView2 Runtime";   Type = "底层库"; Ok = (Test-WebView2Installed) }
        @{ Name = "JetBrains Mono 编程字体";  Type = "字体";   Ok = (Test-JetBrainsMonoInstalled) }
        @{ Name = "7-Zip 极速解压";           Type = "工具";   Ok = ((Test-Path "C:\Program Files\7-Zip\7z.exe") -or [bool](Get-Command "7z" -ErrorAction SilentlyContinue)) }
        @{ Name = "Git for Windows";         Type = "开发";   Ok = ((Test-Path "C:\Program Files\Git\cmd\git.exe") -or [bool](Get-Command "git" -ErrorAction SilentlyContinue)) }
        @{ Name = "Everything 秒搜";          Type = "工具";   Ok = (Test-Path "C:\Program Files\Everything\Everything.exe") }
        @{ Name = "Snipaste 截图贴图";        Type = "工具";   Ok = (Test-Path (Join-Path $toolsDir "Snipaste\Snipaste.exe")) }
        @{ Name = "TrafficMonitor 网速监控";  Type = "极客";   Ok = (Test-Path (Join-Path $toolsDir "TrafficMonitor\TrafficMonitor.exe")) }
        @{ Name = "Visual Studio Code";      Type = "开发";   Ok = [bool](Find-VsCodeCmd) }
        @{ Name = "显示文件扩展名";            Type = "舒适度"; Ok = $showExt }
        @{ Name = "NTFS 长路径支持";          Type = "底层";   Ok = $hasLongPath }
        @{ Name = "Win+V 剪贴板历史";         Type = "舒适度"; Ok = $hasClipHist }
        @{ Name = "深色护眼主题 (Dark)";      Type = "舒适度"; Ok = $isDark }
    )

    Write-Host ""
    Write-Host "  [机房缺库与舒适度红绿灯体检]" -ForegroundColor Yellow
    Write-Host ("    " + (Format-DisplayPadRight "检测项目" 28) + (Format-DisplayPadRight "类别" 10) + "当前状态") -ForegroundColor DarkGray
    Write-Host "    ──────────────────────────────────────────────────────" -ForegroundColor DarkGray

    $passCount = 0
    foreach ($c in $checks) {
        if ($c.Ok) { $passCount++ }
        $stColor = if ($c.Ok) { "Green" } else { "Yellow" }
        $stText = if ($c.Ok) { "[OK] 已就绪" } else { "[SKIP] 缺失 / 未开启" }
        Write-Host ("    " + (Format-DisplayPadRight $c.Name 28)) -ForegroundColor White -NoNewline
        Write-Host (Format-DisplayPadRight $c.Type 10) -ForegroundColor DarkCyan -NoNewline
        Write-Host $stText -ForegroundColor $stColor
    }

    $score = [int][math]::Round(($passCount / $checks.Count) * 100)
    $scoreColor = if ($score -ge 85) { "Green" } elseif ($score -ge 50) { "Yellow" } else { "Red" }
    $grade = if ($score -ge 90) { "S 级 (顶级丝滑满血机房！)" } elseif ($score -ge 75) { "A 级 (非常顺手)" } elseif ($score -ge 50) { "B 级 (可用，建议一键补齐)" } else { "C 级 (毛坯机房，强烈建议按 [1] 一键武装！)" }

    Write-Host ""
    Write-Host "  ══════════════════════════════════════════════════════════" -ForegroundColor DarkCyan
    Write-Host "   当前机房舒适度综合评分 : " -ForegroundColor White -NoNewline
    Write-Host "$score / 100 分  —  $grade" -ForegroundColor $scoreColor
    Write-Host "  ══════════════════════════════════════════════════════════" -ForegroundColor DarkCyan
    $missing = @($checks | Where-Object { -not $_.Ok } | ForEach-Object { $_.Name })
    [void](Add-LabItemResult -Category "机房体检" -Name "缺库与舒适度检查" -Status $(if ($missing.Count -eq 0) { "Success" } else { "Partial" }) -Reason $(if ($missing.Count -eq 0) { "全部就绪" } else { "缺失/未开启：$($missing -join '、')" }))
    return [PSCustomObject]@{ Status = if ($missing.Count -eq 0) { "Success" } else { "Partial" }; Reason = "体检 $passCount / $($checks.Count) 项就绪" }
}

function Invoke-NetworkSpeedTest {
    Write-LabLog "机房真实宽带下载吞吐测速（不占用硬盘空间）" "STEP"

    $curlExe = Join-Path $env:SystemRoot "System32\curl.exe"
    if (-not (Test-Path $curlExe)) {
        Write-LabLog "当前系统未找到 curl.exe，无法执行测速" "WARN"
        return
    }

    # 使用国内高速大节点拉取前 12MB 测试真实下行带宽，直接丢弃至 NUL
    $testNodes = @(
        @{ Name = "阿里云镜像节点"; Url = "https://registry.npmmirror.com/-/binary/git-for-windows/v2.47.1.windows.1/Git-2.47.1-64-bit.exe" },
        @{ Name = "微软国内边缘 CDN"; Url = "https://aka.ms/vs/17/release/vc_redist.x64.exe" }
    )

    foreach ($node in $testNodes) {
        Write-LabLog "正在测速 [$($node.Name)] (拉取 12 MB 数据块)..." "INFO"
        try {
            $out = & $curlExe -L -s -o NUL --connect-timeout 8 --max-time 20 -r 0-12582911 -w "%{speed_download}|%{time_total}|%{size_download}" $node.Url 2>$null
            if ($out -and $out -match '^([\d\.]+)\|([\d\.]+)\|([\d\.]+)$') {
                $bytesPerSec = [double]$Matches[1]
                $timeSec = [double]$Matches[2]
                $sizeBytes = [double]$Matches[3]
                if ($sizeBytes -gt 524288 -and $bytesPerSec -gt 0) {
                    $mbPerSec = [math]::Round($bytesPerSec / 1MB, 2)
                    $mbps = [math]::Round(($bytesPerSec * 8) / 1000000, 1)
                    $lvl = if ($mbps -ge 200) { " 极速起飞！" } elseif ($mbps -ge 50) { " 非常流畅" } elseif ($mbps -ge 15) { "[OK] 正常够用" } else { "[WARN] 校园网偏慢，建议启用 U 盘缓存" }
                    Write-LabLog "测速结果 [$($node.Name)]: 下载均速 ${mbPerSec} MB/s (约 ${mbps} Mbps) — $lvl" "OK"
                    [void](Add-LabItemResult -Category "网络测速" -Name $node.Name -Status "Success" -Reason "${mbPerSec} MB/s，约 ${mbps} Mbps")
                    return
                }
            }
        } catch {}
    }
    [void](Add-LabItemResult -Category "网络测速" -Name "下载吞吐" -Status "Failed" -Reason "测速节点超时或返回数据不足，请检查校园网认证/代理")
}

function Invoke-SafeSignOutCleanup {
    Write-LabLog "实训下课一键清理个人痕迹（保护账号与隐私）" "STEP"

    # 1. 清空剪贴板（兼容 PS 5.1 与 PS 7）
    try {
        & cmd.exe /c "echo off | clip" 2>$null | Out-Null
        Write-LabLog "已清空当前系统剪贴板" "OK"
    } catch {}

    # 2. 清理 Git 全局账号名/邮箱与本机凭证（防止下位同学误用你的账号 push）
    try {
        Update-SessionPath
        $gitCmd = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($gitCmd) {
            & $gitCmd.Source config --global --unset user.name 2>$null
            & $gitCmd.Source config --global --unset user.email 2>$null
            Write-LabLog "已清除 Git 全局 user.name 与 user.email 配置" "OK"
        }
        # 清理 Windows 凭据管理器中常见的 git:https 凭据
        $creds = & cmdkey /list 2>$null | Select-String -Pattern "git:http"
        foreach ($line in $creds) {
            if ($line -match 'Target:\s*(.+)$') {
                $target = $Matches[1].Trim()
                & cmdkey /delete:$target 2>$null | Out-Null
            }
        }
        Write-LabLog "已扫描并清理已保存的 Git 账号登录凭据" "OK"
    } catch {}

    # 3. 清理最近打开文件记录 (Recent) 与 Win+R 运行历史
    try {
        $recentDir = Join-Path $env:APPDATA "Microsoft\Windows\Recent"
        if (Test-Path $recentDir) {
            Get-ChildItem -Path $recentDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Write-LabLog "已清空资源管理器“最近使用的文件”记录" "OK"
        }
        $runMru = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\RunMRU"
        if (Test-Path $runMru) {
            Remove-Item -Path $runMru -Recurse -Force -ErrorAction SilentlyContinue
            Write-LabLog "已清除 Win+R 运行框历史命令" "OK"
        }
    } catch {}

    # 4. 清理用户临时文件夹与 PowerShell 命令历史
    try {
        $psHist = Join-Path $env:APPDATA "Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
        if (Test-Path $psHist) {
            Remove-Item -Path $psHist -Force -ErrorAction SilentlyContinue
            Write-LabLog "已清除 PowerShell 历史命令记录" "OK"
        }
    } catch {}

    Write-LabLog "个人使用痕迹清理完成！祝你下课愉快~" "OK"
}
