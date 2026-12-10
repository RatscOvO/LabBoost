# ==============================================================================
# LabBoost SystemOpt Module v4.3 - 电源、NTFS底层、SSD磁盘、C盘释放与内存深度优化
# ==============================================================================

function Set-RegistryValueSafe {
    param(
        [string]$Path,
        [string]$Name,
        $Value,
        [string]$Type = "DWord"
    )
    try {
        if (-not (Test-Path $Path)) {
            New-Item -Path $Path -Force | Out-Null
        }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -Force -ErrorAction Stop
        $actual = (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name
        if ([string]$actual -ne [string]$Value) { throw "注册表写入后复查不一致：实际 $actual" }
        return $true
    } catch {
        Write-LabLog "写入注册表失败 [$Path -> $Name]: $($_.Exception.Message)" "DEBUG"
        return $false
    }
}

function Repair-EnvironmentPathDoctor {
    param($Config = $null)

    Write-LabLog "正在运行系统 PATH 僵尸路径医生（安全去重 + 剔除流氓残留无效项，保留环境变量占位符）..." "INFO"

    $roguePathRegex = '(?i)(2345|HaoZip|KuaiZip|360Safe|360Zip|360se|360Chrome|BirdWallpaper|LuDaShi|ComputerZ|MiniNews|YuanQi|FeiHuo|Baizhu|DrvCeo|DriverGenius|DriverLife|duba)'
    $totalRemoved = 0
    $totalSavedChars = 0

    $targets = @(
        @{
            Scope  = "User"
            Root   = [Microsoft.Win32.Registry]::CurrentUser
            SubKey = "Environment"
            NeedAdmin = $false
        },
        @{
            Scope  = "Machine"
            Root   = [Microsoft.Win32.Registry]::LocalMachine
            SubKey = "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
            NeedAdmin = $true
        }
    )

    $isAdmin = Test-IsAdministrator
    foreach ($t in $targets) {
        if ($t.NeedAdmin -and -not $isAdmin) {
            [void](Add-LabItemResult -Category "系统优化" -Name "Machine PATH 检查" -Status "Skipped" -Reason "非管理员，仅检查 User PATH")
            continue
        }
        try {
            $key = $t.Root.OpenSubKey($t.SubKey, $true)
            if (-not $key) { continue }
            try {
                # 严禁展开 %SystemRoot% 等环境变量占位符
                $rawPath = [string]$key.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }

                $parts = $rawPath -split ';'
                $seen = @{}
                $cleaned = [System.Collections.Generic.List[string]]::new()
                $removedHere = 0

                foreach ($p in $parts) {
                    $trimmed = $p.Trim()
                    if ([string]::IsNullOrWhiteSpace($trimmed)) {
                        $removedHere++
                        continue
                    }

                    $normKey = $trimmed.TrimEnd('\').ToLowerInvariant()
                    if ($seen.ContainsKey($normKey)) {
                        $removedHere++
                        continue
                    }

                    # 绝不删除含 %...% 变量型路径；仅剔除精确命中流氓特征且目录已不存在的僵尸残留项
                    if ($trimmed -notmatch '%[^%]+%') {
                        if ($trimmed -match $roguePathRegex -and -not (Test-Path $trimmed)) {
                            $removedHere++
                            continue
                        }
                    }

                    $seen[$normKey] = $true
                    $cleaned.Add($trimmed)
                }

                if ($removedHere -gt 0) {
                    $newRaw = ($cleaned.ToArray() -join ';')
                    $savedChars = [math]::Max(0, $rawPath.Length - $newRaw.Length)
                    $key.SetValue("Path", $newRaw, [Microsoft.Win32.RegistryValueKind]::ExpandString)
                    $verifyRaw = [string]$key.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    if ($verifyRaw -ne $newRaw) { throw "PATH 写入后复查不一致" }
                    $totalRemoved += $removedHere
                    $totalSavedChars += $savedChars
                    Write-LabLog "[$($t.Scope) PATH] 已清理 $removedHere 项重复/流氓僵尸路径 (释放 $savedChars 字符长度)" "OK"
                }
            } finally {
                $key.Close()
            }
        } catch {
            Write-LabLog "PATH 体检跳过 [$($t.Scope)]: $($_.Exception.Message)" "DEBUG"
        }
    }

    [void](Add-LabItemResult -Category "系统优化" -Name "PATH 环境变量" -Status "Success" -Reason "清理重复/失效流氓路径 $totalRemoved 项并复查")
    if ($totalRemoved -gt 0) {
        Update-SessionPath
        $script:LabStats.OptimizationsDone.Add("PATH路径去重清僵尸(${totalRemoved}项)")
    } else {
        Write-LabLog "系统与用户 PATH 健康状况良好，未发现重复或流氓僵尸项" "OK"
    }
    return $totalRemoved
}

function Invoke-SafeMemoryTrim {
    try {
        $osBefore = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $freeBeforeMB = if ($osBefore) { [math]::Round($osBefore.FreePhysicalMemory / 1024, 0) } else { 0 }

        if (-not ("LabMemNative" -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class LabMemNative {
    [DllImport("psapi.dll")]
    public static extern bool EmptyWorkingSet(IntPtr hProcess);
}
"@ -ErrorAction SilentlyContinue
        }

        $selfId = $PID
        foreach ($proc in (Get-Process -ErrorAction SilentlyContinue)) {
            if ($proc.Id -eq $selfId -or $proc.Id -le 4) { continue }
            try {
                if ($proc.Handle -ne [IntPtr]::Zero) {
                    [void][LabMemNative]::EmptyWorkingSet($proc.Handle)
                }
            } catch {}
        }
        [System.GC]::Collect()
        Start-Sleep -Milliseconds 300

        $osAfter = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $freeAfterMB = if ($osAfter) { [math]::Round($osAfter.FreePhysicalMemory / 1024, 0) } else { 0 }
        $gained = [math]::Max(0, $freeAfterMB - $freeBeforeMB)
        Write-LabLog "闲置进程内存工作集已安全整理，可用物理内存提升至 ${freeAfterMB} MB (本次释放约 ${gained} MB)" "OK"
        $script:LabStats.OptimizationsDone.Add("内存工作集整理")
    } catch {
        Write-LabLog "内存整理跳过: $($_.Exception.Message)" "DEBUG"
    }
}

function Invoke-SystemOptimization {
    param(
        [Parameter(Mandatory = $true)]
        $Config
    )

    Write-LabLog "阶段 4/5 : 底层硬件性能释放 + NTFS/磁盘/内存深度加速" "STEP"

    $opt = $Config.systemOptimizations
    $isAdmin = Test-IsAdministrator

    # 1. 解锁并切换至【卓越性能】或【高性能】电源计划
    if ($opt.highPerformancePowerPlan) {
        try {
            $ultimateGuid = $null
            $schemes = (& powercfg /list 2>$null) -join "`n"

            if ($schemes -match '([0-9a-fA-F\-]{36})\s+\((?:卓越性能|Ultimate Performance)\)') {
                $ultimateGuid = $Matches[1]
            } else {
                $dupOut = (& powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 2>$null) -join "`n"
                if ($dupOut -match '([0-9a-fA-F\-]{36})') {
                    $ultimateGuid = $Matches[1]
                }
            }

            if ($ultimateGuid) {
                & powercfg /setactive $ultimateGuid 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
                Write-LabLog "电源计划已解锁并激活【卓越性能模式 (Ultimate Performance)】" "OK"
                $script:LabStats.OptimizationsDone.Add("卓越性能电源模式")
            } else {
                & powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
                Write-LabLog "电源计划已切换至【高性能模式 (High Performance)】" "OK"
                $script:LabStats.OptimizationsDone.Add("高性能电源模式")
            }
        } catch {
            Write-LabLog "切换高性能电源模式失败: $($_.Exception.Message)" "WARN"
        }
    }

    # 2. 禁止实训期间屏幕黑屏、硬盘休眠与系统睡眠
    if ($opt.disableSleepAndMonitorTimeout) {
        try {
            & powercfg /change monitor-timeout-ac 0 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
            & powercfg /change disk-timeout-ac 0 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
            & powercfg /change standby-timeout-ac 0 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
            Write-LabLog "已禁用自动黑屏、硬盘休眠与系统睡眠（告别实训挂编译降频）" "OK"
            $script:LabStats.OptimizationsDone.Add("禁止自动休眠降频")
        } catch {
            [void](Add-LabItemResult -Category "系统优化" -Name "禁止自动休眠" -Status "Failed" -Reason $_.Exception.Message)
        }
    }

    # 3. 关闭机房台式机无用的休眠文件，瞬间释放数 GB C 盘空间
    if ($opt.disableHibernationFreeSpace -and $isAdmin) {
        try {
            $hiberFile = "C:\hiberfil.sys"
            $hiberSizeMB = 0
            if (Test-Path $hiberFile -ErrorAction SilentlyContinue) {
                $hiberSizeMB = [math]::Round((Get-Item $hiberFile -Force -ErrorAction SilentlyContinue).Length / 1MB, 1)
            }
            & powercfg /h off 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "powercfg 退出码 $LASTEXITCODE" }
            if ($hiberSizeMB -gt 0) {
                $script:LabStats.DiskFreedMB += $hiberSizeMB
                Write-LabLog "已关闭系统休眠文件 (hiberfil.sys)，瞬间为 C 盘释放 $hiberSizeMB MB 宝贵空间！" "OK"
            } else {
                Write-LabLog "已确保关闭系统休眠文件，避免 C 盘空间被占用" "OK"
            }
            $script:LabStats.OptimizationsDone.Add("关闭休眠释放C盘")
        } catch {
            [void](Add-LabItemResult -Category "系统优化" -Name "关闭休眠文件" -Status "Failed" -Reason $_.Exception.Message)
        }
    } elseif ($opt.disableHibernationFreeSpace -and -not $isAdmin) {
        [void](Add-LabItemResult -Category "系统优化" -Name "关闭休眠文件" -Status "Skipped" -Reason "需要管理员权限")
    }

    # 4. NTFS 文件系统底层读写提速（大幅加快编译、npm install 与 git status）
    if ($opt.ntfsFilesystemBoost -and $isAdmin) {
        try {
            & fsutil behavior set disablelastaccess 1 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "fsutil 退出码 $LASTEXITCODE" }
            # 8.3 短文件名默认不禁用：老旧教学软件（VC6/汇编/单片机工具）可能依赖短路径。
            # 仅当 config systemOptimizations.disable8dot3ShortNames=true 时才禁用。
            if ($opt.disable8dot3ShortNames) {
                & fsutil behavior set disable8dot3 1 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "fsutil 退出码 $LASTEXITCODE" }
            }
            & fsutil behavior set memoryusage 2 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) { throw "fsutil 退出码 $LASTEXITCODE" }
            Write-LabLog "NTFS 底层加速已应用（禁写最后访问时间戳、扩大NTFS内存缓存；8.3短文件名默认保留）" "OK"
            $script:LabStats.OptimizationsDone.Add("NTFS底层读写加速")
        } catch {
            [void](Add-LabItemResult -Category "系统优化" -Name "NTFS 设置" -Status "Failed" -Reason $_.Exception.Message)
        }
    } elseif ($opt.ntfsFilesystemBoost -and -not $isAdmin) {
        [void](Add-LabItemResult -Category "系统优化" -Name "NTFS 设置" -Status "Skipped" -Reason "需要管理员权限")
    }

    # 5. 智能识别 SSD 并减负冗余后台磁盘索引服务
    if ($opt.ssdSmartOptimization -and $isAdmin) {
        try {
            $hasSsd = $false
            $disks = Get-PhysicalDisk -ErrorAction SilentlyContinue
            if ($disks | Where-Object { $_.MediaType -eq "SSD" }) { $hasSsd = $true }

            if ($hasSsd) {
                $sysMain = Get-Service -Name "SysMain" -ErrorAction SilentlyContinue
                if ($sysMain -and $sysMain.Status -eq "Running") {
                    Stop-Service -Name "SysMain" -Force -ErrorAction SilentlyContinue
                    Write-LabLog "检测到 SSD 固态硬盘，已暂停 SysMain(Superfetch) 服务减少无意义磁盘占用" "OK"
                    $script:LabStats.OptimizationsDone.Add("SSD停用SysMain减负")
                }
            }

            # 如果已装好毫秒级 Everything，暂停笨重的 Windows Search 后台扫盘服务
            if (Test-Path "C:\Program Files\Everything\Everything.exe") {
                $wsearch = Get-Service -Name "WSearch" -ErrorAction SilentlyContinue
                if ($wsearch -and $wsearch.Status -eq "Running") {
                    Stop-Service -Name "WSearch" -Force -ErrorAction SilentlyContinue
                    Write-LabLog "Everything 已接管全盘秒搜，已暂停高占用 Windows Search 后台扫盘服务" "OK"
                    $script:LabStats.OptimizationsDone.Add("停用笨重WSearch索引")
                }
            }
        } catch {}
    }

    # 6. 关闭 GameDVR / Xbox 后台录屏开销
    if ($opt.disableGameDvrOverhead) {
        [void](Set-RegistryValueSafe -Path "HKCU:\System\GameConfigStore" -Name "GameDVR_Enabled" -Value 0 -Type "DWord")
        if ($isAdmin) {
            [void](Set-RegistryValueSafe -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR" -Name "AllowGameDVR" -Value 0 -Type "DWord")
        }
        Write-LabLog "已关闭 GameDVR / Xbox 后台录屏钩子，释放核显与前台窗口帧率开销" "OK"
        $script:LabStats.OptimizationsDone.Add("关闭GameDVR录屏开销")
    }

    # 7. 启用 Windows 系统长路径支持 (>260 字符)
    if ($opt.enableLongPaths -and $isAdmin) {
        if (Set-RegistryValueSafe -Path "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" -Name "LongPathsEnabled" -Value 1 -Type "DWord") {
            Write-LabLog "已启用 NTFS 长路径支持 (LongPathsEnabled = 1)，彻底避免深层代码目录报错" "OK"
            $script:LabStats.OptimizationsDone.Add("启用NTFS长路径支持")
        }
    }

    # 8. 实训期间临时压制 Windows Update 后台抢网/抢磁盘
    if ($opt.pauseWindowsUpdateSession -and $isAdmin) {
        try {
            $expiry = (Get-Date).AddDays(7).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            $uxPath = "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings"
            [void](Set-RegistryValueSafe -Path $uxPath -Name "PauseUpdatesExpiryTime" -Value $expiry -Type "String")
            [void](Set-RegistryValueSafe -Path $uxPath -Name "PauseFeatureUpdatesEndTime" -Value $expiry -Type "String")
            [void](Set-RegistryValueSafe -Path $uxPath -Name "PauseQualityUpdatesEndTime" -Value $expiry -Type "String")

            foreach ($svcName in @("wuauserv", "UsoSvc")) {
                $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
                if ($svc -and $svc.Status -eq "Running") {
                    Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
                }
            }
            Write-LabLog "已暂停本次实训会话的 Windows 自动更新（杜绝上课途中后台 100% 占盘抢网）" "OK"
            $script:LabStats.OptimizationsDone.Add("暂停实训期后台系统更新")
        } catch {}
    }

    # 9. 关闭后台遥测诊断与系统推广广告
    if ($opt.reduceTelemetryAndAds) {
        if ($isAdmin) {
            try {
                $diag = Get-Service -Name "DiagTrack" -ErrorAction SilentlyContinue
                if ($diag -and $diag.Status -eq "Running") {
                    Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
                }
                [void](Set-RegistryValueSafe -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection" -Name "AllowTelemetry" -Value 0 -Type "DWord")
            } catch {}
        }
        $cdmPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        foreach ($prop in @("SystemPaneSuggestionsEnabled", "SoftLandingEnabled", "SubscribedContent-338388Enabled", "SubscribedContent-338389Enabled", "SubscribedContent-353694Enabled", "SubscribedContent-353696Enabled")) {
            [void](Set-RegistryValueSafe -Path $cdmPath -Name $prop -Value 0 -Type "DWord")
        }
        Write-LabLog "已关闭系统遥测诊断服务与推广广告推送" "OK"
        $script:LabStats.OptimizationsDone.Add("关闭遥测与系统推广")
    }

    # 10. 清理临时垃圾文件释放 C 盘空间（H14: 只清当前用户 Temp，
    # 系统 Temp 交给 SafeOptimize 黄项单独确认；containment/reparse/年龄复查）
    if ($opt.cleanTempFiles) {
        $freedBytes = 0
        $lockedCount = 0
        $cutoff = (Get-Date).AddDays(-1)
        $userTempRoot = Join-Path $env:LOCALAPPDATA "Temp"
        if ((Test-Path -LiteralPath $userTempRoot -PathType Container) -and -not (Test-LabReparsePoint -Path $userTempRoot)) {
            $stack = [System.Collections.Generic.Stack[string]]::new()
            $stack.Push($userTempRoot)
            while ($stack.Count -gt 0) {
                $dir = $stack.Pop()
                foreach ($child in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
                    if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    if ($child.PSIsContainer) { $stack.Push($child.FullName); continue }
                    if ($child.LastWriteTime -ge $cutoff) { continue }
                    try {
                        if (-not (Test-LabPathUnderRoot -Path $child.FullName -Root $userTempRoot)) { $lockedCount++; continue }
                        $current = Get-Item -LiteralPath $child.FullName -Force -ErrorAction Stop
                        if ($current.LastWriteTime -ge $cutoff -or ($current.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
                        $len = $current.Length
                        Remove-Item -LiteralPath $child.FullName -Force -ErrorAction Stop
                        $freedBytes += $len
                    } catch { $lockedCount++ }
                }
            }
        }
        $freedMB = [math]::Round($freedBytes / 1MB, 2)
        $script:LabStats.DiskFreedMB += $freedMB
        [void](Add-LabItemResult -Category "系统优化" -Name "临时文件清理" -Status $(if ($lockedCount -eq 0) { "Success" } else { "Partial" }) -Reason "仅清理当前用户 Temp 中 1 天前文件（系统 Temp 不在此清理），释放 $freedMB MB；占用/无权限 $lockedCount 个")
        $script:LabStats.OptimizationsDone.Add("清理临时垃圾(${freedMB}MB)")
    }

    # 11. 系统 PATH 僵尸路径安全去重体检
    [void](Repair-EnvironmentPathDoctor -Config $Config)

    # 12. 安全整理闲置进程物理内存工作集
    if ($opt.trimWorkingSetMemory) {
        Invoke-SafeMemoryTrim
    }
    $failed = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "系统优化" -and $_.Status -in @("Failed", "Partial") })
    return [PSCustomObject]@{ Status = if ($failed.Count -eq 0) { "Success" } else { "Partial" }; Reason = "系统优化完成，失败/部分成功 $($failed.Count) 项" }
}
