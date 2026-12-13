# ==============================================================================
# LabBoost ComfortOpt Module v4.3 - 全维度使用舒适度天花板调优
# 视觉护眼、字体平滑、零误触键鼠、Win+V剪贴板历史、清爽任务栏、炫酷PowerShell终端美化
# ==============================================================================

function Invoke-ComfortOptimization {
    param(
        [Parameter(Mandatory = $true)]
        $Config
    )

    Write-LabLog "阶段 5/5 : 全维度使用舒适度拉满（视觉护眼 / 键鼠跟手 / 清爽任务栏 / 终端美化）" "STEP"

    $c = $Config.comfortOptimizations
    if (-not $c) {
        [void](Add-LabItemResult -Category "舒适度优化" -Name "配置" -Status "Skipped" -Reason "config.json 缺少 comfortOptimizations")
        return [PSCustomObject]@{ Status = "Skipped"; Reason = "缺少舒适度配置" }
    }
    $script:LabRegistryResults = [System.Collections.Generic.List[bool]]::new()
    $isAdmin = Test-IsAdministrator
    $osBuild = [System.Environment]::OSVersion.Version.Build

    # 准备 Win32 SystemParametersInfo 热生效桥接，使鼠标/键盘/视觉设置无需重启立刻生效
    if (-not ("LabSpiNative" -as [type])) {
        try {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class LabSpiNative {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
}
"@ -ErrorAction SilentlyContinue
        } catch {}
    }

    # 1. 一键全局深色护眼主题 (Dark Mode)
    if ($c.enableDarkMode) {
        $themePath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $themePath -Name "AppsUseLightTheme" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $themePath -Name "SystemUsesLightTheme" -Value 0 -Type "DWord"))
        Write-LabLog "已切换为全局深色护眼模式 (Dark Mode)，告别机房惨白刺眼屏幕！" "OK"
        $script:LabStats.ComfortTweaksDone.Add("全局深色护眼主题")
    }

    # 2. 开启 ClearType 字体抗锯齿与平滑边缘
    if ($c.enableClearTypeAndFontSmooth) {
        $deskPath = "HKCU:\Control Panel\Desktop"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "FontSmoothing" -Value "2" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "FontSmoothingType" -Value 2 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "FontSmoothingGamma" -Value 1200 -Type "DWord"))
        try {
            # SPI_SETFONTSMOOTHING = 0x004B
            [void][LabSpiNative]::SystemParametersInfo(0x004B, 1, [IntPtr]::Zero, 3)
        } catch {}
        Write-LabLog "ClearType 字体平滑抗锯齿已开启，告别机房锯齿发虚文字" "OK"
        $script:LabStats.ComfortTweaksDone.Add("ClearType字体平滑")
    }

    # 3. 零拖影高响应视觉动效（兼顾丝滑流畅与清晰文字）
    if ($c.snappyVisualEffects) {
        $deskPath = "HKCU:\Control Panel\Desktop"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "MenuShowDelay" -Value "10" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "AutoEndTasks" -Value "1" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "HungAppTimeout" -Value "2000" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "WaitToKillAppTimeout" -Value "2000" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $deskPath -Name "DragFullWindows" -Value "1" -Type "String"))
        # 关闭窗口最小化/最大化慢动作动画与毛玻璃透明损耗
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Control Panel\Desktop\WindowMetrics" -Name "MinAnimate" -Value "0" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "EnableTransparency" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "TaskbarAnimations" -Value 0 -Type "DWord"))
        Write-LabLog "高帧率跟手视觉调优已应用（关闭透明毛玻璃与窗口缩放拖影，菜单10ms瞬弹）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("零拖影高响应动效")
    }

    # 4. 开发者文件资源管理器满配
    if ($c.developerExplorerSettings) {
        $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "HideFileExt" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "Hidden" -Value 1 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "LaunchTo" -Value 1 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer" -Name "ShowRecent" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer" -Name "ShowFrequent" -Value 0 -Type "DWord"))
        Write-LabLog "资源管理器已优化（显示全部扩展名、显示 .git/.env 隐藏文件、默认打开此电脑）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("开发者资源管理器")
    }

    # 5. Windows 11 恢复经典右键菜单
    if ($c.win11ClassicContextMenu -and $osBuild -lt 22000) {
        [void](Add-LabItemResult -Category "舒适度优化" -Name "Win11 经典右键菜单" -Status "Skipped" -Reason "当前 Build $osBuild 不是 Windows 11")
    }
    if ($c.win11ClassicContextMenu -and $osBuild -ge 22000) {
        try {
            $clsidPath = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
            if (-not (Test-Path $clsidPath)) { New-Item -Path $clsidPath -Force | Out-Null }
            Set-ItemProperty -Path $clsidPath -Name "(Default)" -Value "" -Force
            Write-LabLog "已恢复 Windows 11 经典一级右键菜单（Git / VS Code / 7-Zip 一点即达）" "OK"
            $script:LabStats.ComfortTweaksDone.Add("Win11经典右键菜单")
        } catch {}
    }

    # 6. 关闭开始菜单 Bing 联网搜索与广告推荐
    if ($c.disableBingSearchInStart) {
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Policies\Microsoft\Windows\Explorer" -Name "DisableSearchBoxSuggestions" -Value 1 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "BingSearchEnabled" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "CortanaConsent" -Value 0 -Type "DWord"))
        Write-LabLog "已关闭开始菜单 Bing 联网卡顿搜索，本地应用瞬间出结果" "OK"
        $script:LabStats.ComfortTweaksDone.Add("屏蔽开始菜单联网搜索")
    }

    # 7. 彻底关闭粘滞键/筛选键/切换键误触弹窗（连按5下Shift不再打断写代码！）
    if ($c.disableStickyAndFilterKeys) {
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Control Panel\Accessibility\StickyKeys" -Name "Flags" -Value "506" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Control Panel\Accessibility\Keyboard Response" -Name "Flags" -Value "122" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Control Panel\Accessibility\ToggleKeys" -Name "Flags" -Value "58" -Type "String"))
        Write-LabLog "已彻底关闭粘滞键/筛选键误触弹窗（狂敲 Shift 再也不弹“嘀嘀嘀”干扰）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("禁用粘滞键误触弹窗")
    }

    # 8. 关闭鼠标加速度（取消“提高指针精确度”，指哪打哪不飘移！）
    if ($c.disableMouseAcceleration) {
        $mousePath = "HKCU:\Control Panel\Mouse"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $mousePath -Name "MouseSpeed" -Value "0" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $mousePath -Name "MouseThreshold1" -Value "0" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $mousePath -Name "MouseThreshold2" -Value "0" -Type "String"))
        try {
            # SPI_SETMOUSE = 0x0004 -> {threshold1, threshold2, speed} 全 0 即线性无加速
            $mouseParams = [int[]]@(0, 0, 0)
            [void][LabSpiNative]::SystemParametersInfo(0x0004, 0, $mouseParams, 3)
        } catch {}
        Write-LabLog "已关闭鼠标加速度（1:1 线性精准定位，选代码点按钮彻底不飘移）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("关闭鼠标加速度")
    }

    # 9. 极致键盘重复延迟与重复速率（长按删代码、移动光标丝滑如飞）
    if ($c.fastKeyboardRepeatRate) {
        $kbPath = "HKCU:\Control Panel\Keyboard"
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $kbPath -Name "KeyboardDelay" -Value "0" -Type "String"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $kbPath -Name "KeyboardSpeed" -Value "31" -Type "String"))
        try {
            # SPI_SETKEYBOARDDELAY = 0x0017 (0=最短250ms), SPI_SETKEYBOARDSPEED = 0x000B (31=最快约30次/秒)
            [void][LabSpiNative]::SystemParametersInfo(0x0017, 0, [IntPtr]::Zero, 3)
            [void][LabSpiNative]::SystemParametersInfo(0x000B, 31, [IntPtr]::Zero, 3)
        } catch {}
        Write-LabLog "键盘重复速率已拉满（最短触发延迟 + 最快退格/光标移动速率）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("键盘极速响应调优")
    }

    # 10. 一键开启 Win + V 全局多项剪贴板历史记录
    if ($c.enableClipboardHistory) {
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Clipboard" -Name "EnableClipboardHistory" -Value 1 -Type "DWord"))
        Write-LabLog "已开启【Win + V】多项剪贴板历史，复制多段代码再也不用反复切窗！" "OK"
        $script:LabStats.ComfortTweaksDone.Add("开启Win+V剪贴板历史")
    }

    # 11. 任务栏极简清爽化（隐藏资讯小组件、大白框搜索改极简图标、隐藏无用按钮）
    if ($c.cleanTaskbarClutter) {
        $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        # Win11 隐藏小组件(TaskbarDa)、聊天(TaskbarMn)、任务视图(ShowTaskViewButton)
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "TaskbarDa" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "TaskbarMn" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "ShowTaskViewButton" -Value 0 -Type "DWord"))
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $advPath -Name "ShowCortanaButton" -Value 0 -Type "DWord"))
        # Win10 隐藏任务栏“资讯和兴趣”天气广告栏
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Feeds" -Name "ShellFeedsTaskbarViewMode" -Value 2 -Type "DWord"))
        # 任务栏搜索大白框改为极简搜索图标 (1 = 图标)
        $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search" -Name "SearchboxTaskbarMode" -Value 1 -Type "DWord"))
        Write-LabLog "任务栏已极简去广告（隐藏资讯小组件/大白搜索框/Cortana，空间瞬间清爽）" "OK"
        $script:LabStats.ComfortTweaksDone.Add("任务栏极简清爽化")
    }

    # 12. 开启 Windows 开发者模式（允许免管理员创建软链接 symlink）
    if ($c.enableDeveloperMode -and -not $isAdmin) {
        [void](Add-LabItemResult -Category "舒适度优化" -Name "Windows 开发者模式" -Status "Skipped" -Reason "需要管理员权限")
    }
    if ($c.enableDeveloperMode -and $isAdmin) {
        $devPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock"
        if (Set-RegistryValueSafe -Path $devPath -Name "AllowDevelopmentWithoutDevLicense" -Value 1 -Type "DWord") {
            Write-LabLog "已开启 Windows 开发者模式（支持免管理员创建符号链接，现代工具零阻碍）" "OK"
            $script:LabStats.ComfortTweaksDone.Add("开启Windows开发者模式")
        }
    }

    # 13. 自动部署高颜值极客 PowerShell 终端配置 ($PROFILE)
    if ($c.setupPowerShellGeekProfile) {
        try {
            $profileScript = @'
# === LabBoost 极客终端自动美化配置 ===
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    if (Get-Module -ListAvailable -Name PSReadLine) {
        Import-Module PSReadLine -ErrorAction SilentlyContinue
        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward -ErrorAction SilentlyContinue
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward -ErrorAction SilentlyContinue
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete -ErrorAction SilentlyContinue
    }
} catch {}

function prompt {
    $loc = (Get-Location).Path
    $shortLoc = $loc.Replace($env:USERPROFILE, "~")
    $gitBranch = ""
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $b = git rev-parse --abbrev-ref HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $b) { $gitBranch = " ($b)" }
    }
    Write-Host "[" -NoNewline -ForegroundColor DarkGray
    Write-Host (Get-Date -Format "HH:mm") -NoNewline -ForegroundColor DarkCyan
    Write-Host "] " -NoNewline -ForegroundColor DarkGray
    Write-Host $shortLoc -NoNewline -ForegroundColor Green
    if ($gitBranch) { Write-Host $gitBranch -NoNewline -ForegroundColor Magenta }
    Write-Host " >" -NoNewline -ForegroundColor Yellow
    return " "
}

# 常用极客快捷命令
function ll { Get-ChildItem -Force @args | Format-Table Mode, LastWriteTime, Length, Name -AutoSize }
function gs { git status -sb @args }
function gl { git log --oneline --graph -n 15 @args }
function mkcd { param([string]$Dir) New-Item -ItemType Directory -Path $Dir -Force | Out-Null; Set-Location $Dir }
function myip { (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' }).IPAddress }
function killport {
    param([Parameter(Mandatory=$true)][int]$Port)
    $pids = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -gt 4 } | Select-Object -ExpandProperty OwningProcess -Unique)
    if ($pids.Count -eq 0) { Write-Host "端口 $Port 当前空闲" -ForegroundColor Green; return }
    foreach ($id in $pids) {
        $p = Get-Process -Id $id -ErrorAction SilentlyContinue
        Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
        Write-Host "已终止 $($p.ProcessName) (PID=$id)，端口 $Port 已释放" -ForegroundColor Yellow
    }
}
function packcode {
    param([string]$Dir = (Get-Location).Path)
    $name = Split-Path $Dir -Leaf
    $zip = Join-Path ([Environment]::GetFolderPath("Desktop")) "${name}_$(Get-Date -Format 'MMdd_HHmm').zip"
    $ex = @("node_modules",".venv","venv","__pycache__",".git","target","dist","build","bin","obj")
    if (Test-Path "C:\Program Files\7-Zip\7z.exe") {
        $a = @("a","-tzip","-mx=5") + ($ex | ForEach-Object { "-xr!$_" }) + @($zip, (Join-Path $Dir "*"))
        & "C:\Program Files\7-Zip\7z.exe" @a | Out-Null
    } else {
        $tmp = Join-Path $env:TEMP "pack_$(Get-Random)"
        $ra = @($Dir, $tmp, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/XD") + $ex
        & robocopy @ra | Out-Null
        Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $zip -Force
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "已闪电打包至桌面: $zip" -ForegroundColor Green
}
'@
            $docsDir = [Environment]::GetFolderPath("MyDocuments")
            $profileTargets = @(
                (Join-Path $docsDir "WindowsPowerShell\Microsoft.PowerShell_profile.ps1"),
                (Join-Path $docsDir "PowerShell\Microsoft.PowerShell_profile.ps1")
            )
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            foreach ($pt in $profileTargets) {
                $pDir = Split-Path $pt -Parent
                if (-not (Test-Path $pDir)) { New-Item -ItemType Directory -Path $pDir -Force | Out-Null }
                if (Test-Path $pt) { Copy-Item -LiteralPath $pt -Destination "$pt.labboost.bak" -Force }
                [System.IO.File]::WriteAllText($pt, $profileScript, $utf8Bom)
            }

            # 同步美化原生 cmd/PowerShell 控制台（深邃暗黑 + QuickEdit 右键粘贴 + 3000行缓冲）
            $consoleReg = "HKCU:\Console"
            $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $consoleReg -Name "QuickEdit" -Value 1 -Type "DWord"))
            $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $consoleReg -Name "InsertMode" -Value 1 -Type "DWord"))
            $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $consoleReg -Name "ColorTable00" -Value 0x001E1916 -Type "DWord"))
            $script:LabRegistryResults.Add([bool](Set-RegistryValueSafe -Path $consoleReg -Name "ScreenBufferSize" -Value 0x0BB80078 -Type "DWord"))

            # 若机房存在 Windows Terminal，顺手注入 JetBrains Mono 字体与暗黑磨砂外观
            $wtSettings = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
            if (Test-Path $wtSettings) {
                try {
                    $wtObj = Get-Content -Path $wtSettings -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($wtObj -and $wtObj.profiles -and $wtObj.profiles.defaults) {
                        $wtObj.profiles.defaults | Add-Member -NotePropertyName "colorScheme" -NotePropertyValue "One Half Dark" -Force
                        $wtObj.profiles.defaults | Add-Member -NotePropertyName "useAcrylic" -NotePropertyValue $true -Force
                        $wtObj.profiles.defaults | Add-Member -NotePropertyName "opacity" -NotePropertyValue 88 -Force
                        $wtObj.profiles.defaults | Add-Member -NotePropertyName "font" -NotePropertyValue ([PSCustomObject]@{ face = "JetBrains Mono"; size = 12 }) -Force
                        $wtObj | ConvertTo-Json -Depth 12 | Out-File -FilePath $wtSettings -Encoding UTF8
                    }
                } catch {}
            }

            Write-LabLog "极客终端全面升级（彩色Git分支提示符、原生控制台暗黑化、WT磨砂字体、快捷命令 killport/packcode/ll/gs/gl）" "OK"
            $script:LabStats.ComfortTweaksDone.Add("全终端暗黑颜值与快捷命令")
        } catch {
            Write-LabLog "写入 PowerShell 终端美化配置失败: $($_.Exception.Message)" "DEBUG"
        }
    }

    # 14. 热重启资源管理器使全部暗黑主题、任务栏、扩展名与经典右键立即生效
    if ($c.restartExplorerAfterTweaks) {
        try {
            Write-LabLog "正在热重载 Windows 资源管理器使暗黑主题、任务栏与右键菜单立刻生效..." "INFO"
            Stop-Process -Name "explorer" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 700
            if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) {
                Start-Process "explorer.exe"
            }
            if (Get-Process -Name "explorer" -ErrorAction SilentlyContinue) {
                Write-LabLog "资源管理器已热重载" "OK"
            } else {
                [void](Add-LabItemResult -Category "舒适度优化" -Name "重启资源管理器" -Status "Failed" -Reason "Explorer 未能自动恢复，请按 Ctrl+Shift+Esc 新建 explorer.exe")
            }
        } catch {
            [void](Add-LabItemResult -Category "舒适度优化" -Name "重启资源管理器" -Status "Failed" -Reason $_.Exception.Message)
        }
    }
    $registryFailed = @($script:LabRegistryResults | Where-Object { -not $_ }).Count
    if ($registryFailed -gt 0) {
        [void](Add-LabItemResult -Category "舒适度优化" -Name "注册表调优" -Status "Partial" -Reason "$registryFailed 项注册表写入或复查失败，详见日志")
    } else {
        [void](Add-LabItemResult -Category "舒适度优化" -Name "注册表调优" -Status "Success" -Reason "全部注册表调优写入后复查通过")
    }
    return [PSCustomObject]@{ Status = if ($registryFailed -eq 0) { "Success" } else { "Partial" }; Reason = "舒适度优化完成，注册表失败 $registryFailed 项" }
}

# 快速方案只写固定的当前用户键值。备份不提供任意写入路径。
function Get-LabStylePlan {
    param([ValidateSet("glass","night","lite")]$Style)
    $light = [int]($Style -ne "night")
    $glass = [int]($Style -ne "lite")
    $theme = "Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    $explorer = "Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    $desktop = "Control Panel\Desktop"
    @(
        @{ key=$theme; name="AppsUseLightTheme"; value=$light }
        @{ key=$theme; name="SystemUsesLightTheme"; value=$light }
        @{ key=$theme; name="EnableTransparency"; value=$glass }
        @{ key=$desktop; name="FontSmoothing"; value="2" }
        @{ key=$desktop; name="FontSmoothingType"; value=2 }
        @{ key=$desktop; name="MenuShowDelay"; value="120" }
        @{ key="$desktop\WindowMetrics"; name="MinAnimate"; value=[string]$glass }
        @{ key=$explorer; name="HideFileExt"; value=0 }
        @{ key=$explorer; name="LaunchTo"; value=1 }
        @{ key=$explorer; name="TaskbarAnimations"; value=$glass }
        @{ key="Software\Microsoft\Windows\CurrentVersion\Search"; name="SearchboxTaskbarMode"; value=1 }
        @{ key="Control Panel\Keyboard"; name="KeyboardDelay"; value="1" }
        @{ key="Control Panel\Keyboard"; name="KeyboardSpeed"; value="30" }
        @{ key="Software\Microsoft\Windows\CurrentVersion\GameDVR"; name="HistoricalCaptureEnabled"; value=0 }
    )
}

function Set-LabDesktopStyle {
    param([ValidateSet("glass","night","lite","restore")]$Style)
    $ErrorActionPreference = "Stop"
    $restore = $Style -eq "restore"
    $plan = Get-LabStylePlan -Style $(if ($restore) { "glass" } else { $Style })
    $user = [Microsoft.Win32.Registry]::CurrentUser
    $backup = $user.CreateSubKey("Software\LabBoost\Desktop")
    try {
        $raw = $backup.GetValue("OriginalV1")
        if (-not $raw) {
            if ($restore) { throw "当前用户还没有桌面方案备份" }
            $snapshot = foreach ($item in $plan) {
                $key = $user.OpenSubKey($item.key)
                $value = $null
                if ($key) {
                    try {
                        $value = $key.GetValue($item.name)
                        if ($null -ne $value -and $key.GetValueKind($item.name).ToString() -notin @("String","DWord")) {
                            throw "无法无损备份 $($item.name)，已停止"
                        }
                    } finally { $key.Dispose() }
                }
                @{ name=$item.name; value=$value }
            }
            $raw = $snapshot | ConvertTo-Json -Compress
            $backup.SetValue("OriginalV1",$raw)
            if ($backup.GetValue("OriginalV1") -cne $raw) { throw "未能写入桌面备份" }
        }
        $original = @($raw | ConvertFrom-Json)
        if ($original.Count -ne $plan.Count) { throw "桌面备份不完整" }
        for ($i=0; $i -lt $plan.Count; $i++) {
            $old = $original[$i]
            if ($old.name -cne $plan[$i].name -or
                ($null -ne $old.value -and $old.value -isnot [string] -and $old.value -isnot [int] -and $old.value -isnot [long])) {
                throw "桌面备份格式不符"
            }
        }
        for ($i=0; $i -lt $plan.Count; $i++) {
            $item = $plan[$i]
            $value = $item.value
            if ($restore) { $value = $original[$i].value }
            $key = $user.CreateSubKey($item.key)
            try {
                if ($null -eq $value) { $key.DeleteValue($item.name,$false) }
                elseif ($value -is [string]) { $key.SetValue($item.name,$value,"String") }
                else { $key.SetValue($item.name,[int]$value,"DWord") }
                $actual = $key.GetValue($item.name)
                if (($null -eq $actual) -ne ($null -eq $value) -or [string]$actual -cne [string]$value) {
                    throw "复查未通过 $($item.name)"
                }
            } finally { $key.Dispose() }
        }
        if ($restore) { $backup.DeleteValue("OriginalV1") }
    } finally { $backup.Dispose() }
    try {
        if (-not ("LabStyleNotify" -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LabStyleNotify {
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    public static extern IntPtr SendNotifyMessage(IntPtr h, uint m, IntPtr w, string l);
}
'@
        }
        [void][LabStyleNotify]::SendNotifyMessage([IntPtr]65535,26,[IntPtr]0,"ImmersiveColorSet")
    } catch { Write-LabLog "桌面通知未送达，重新登录后生效" "WARN" }
    Write-LabLog "桌面方案 $Style 已写入并复查 $($plan.Count) 项，部分设置需重新登录" "OK"
}
