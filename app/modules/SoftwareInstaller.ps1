# ==============================================================================
# LabBoost SoftwareInstaller Module v4.3
# 支持 Aria2c 16线程下载、边下边装后台异步预取流水线、多源镜像回退、U盘缓存防劫持校验与秒装
# ==============================================================================

function Expand-GitHubMirrorUrls {
    param(
        [string]$RawGitHubUrl,
        $MirrorContext
    )
    $list = [System.Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrWhiteSpace($RawGitHubUrl)) { return @() }

    $proxies = @()
    if ($MirrorContext -and $MirrorContext.AliveGitHubProxies -and $MirrorContext.AliveGitHubProxies.Count -gt 0) {
        $proxies = @($MirrorContext.AliveGitHubProxies)
    } elseif ($MirrorContext -and $MirrorContext.PSObject.Properties["GitHubProxiesProbed"] -and $MirrorContext.GitHubProxiesProbed) {
        # 已探测且无存活代理时，不再回退到已知失效节点。
        $proxies = @()
    } else {
        $proxies = @("https://gh-proxy.org/", "https://gh-proxy.com/", "https://ghfast.top/")
    }

    if ($MirrorContext -and $MirrorContext.UseDomesticMirror) {
        foreach ($px in $proxies) { $list.Add("${px}${RawGitHubUrl}") }
        $list.Add($RawGitHubUrl)
    } else {
        $list.Add($RawGitHubUrl)
        foreach ($px in $proxies) { $list.Add("${px}${RawGitHubUrl}") }
    }
    return $list.ToArray()
}

function Expand-LabArchive {
    param(
        [string]$ArchivePath,
        [string]$DestinationPath
    )
    if (-not (Test-Path $ArchivePath -PathType Leaf)) {
        throw "压缩包不存在：$ArchivePath"
    }
    # 解压前校验每个条目路径，拒绝绝对路径/盘符/.. 穿越（zip-slip），不依赖解压工具自身。
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        $archiveCheck = [System.IO.Compression.ZipFile]::OpenRead($ArchivePath)
        try {
            foreach ($entry in $archiveCheck.Entries) {
                $entryName = $entry.FullName.Replace('\', '/')
                if ($entryName -match '^([A-Za-z]:)?/' -or $entryName -match '(^|/)\.\.(/|$)') {
                    throw "ZIP 条目路径不安全，拒绝解压：$($entry.FullName)"
                }
            }
        } finally { $archiveCheck.Dispose() }
    } catch {
        if ($_.Exception.Message -match 'ZIP 条目路径不安全') { throw }
        throw "ZIP 条目校验失败，拒绝解压：$($_.Exception.Message)"
    }
    if (-not (Test-Path $DestinationPath)) {
        New-Item -ItemType Directory -Path $DestinationPath -Force -ErrorAction Stop | Out-Null
    }
    if (Test-Path "C:\Program Files\7-Zip\7z.exe") {
        $output = & "C:\Program Files\7-Zip\7z.exe" x $ArchivePath "-o$DestinationPath" -y 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "7-Zip 解压失败，退出码 $LASTEXITCODE：$(($output | Select-Object -Last 3) -join ' | ')"
        }
    } else {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $DestinationPath -Force -ErrorAction Stop
    }
}

function Get-LabInstallerExitReason {
    param([int]$ExitCode)
    switch ($ExitCode) {
        0 { return "安装器返回成功" }
        5 { return "权限不足（退出码 5），请以管理员身份重试" }
        1603 { return "MSI 安装致命错误（1603），常见于权限、服务或旧版本冲突" }
        1618 { return "另一个安装正在进行（1618），请稍后重试" }
        1638 { return "已存在另一版本（1638），需复查目标版本是否满足要求" }
        3010 { return "安装完成但需要重启（3010）" }
        default { return "安装器退出码 $ExitCode" }
    }
}

function Install-TrueTypeFontImmediate {
    param([string]$FontFilePath)
    if (-not (Test-Path $FontFilePath)) { return $false }

    $fileName = Split-Path $FontFilePath -Leaf
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
    $destPath = Join-Path "$env:SystemRoot\Fonts" $fileName

    try {
        if (-not (Test-Path $destPath)) {
            Copy-Item -Path $FontFilePath -Destination $destPath -Force -ErrorAction Stop
        }
        $regPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
        Set-ItemProperty -Path $regPath -Name "$baseName (TrueType)" -Value $fileName -Type String -Force -ErrorAction SilentlyContinue

        # 调用 Win32 GDI API 立即热注册字体，无需注销或重启电脑即可在 VS Code / 终端生效
        if (-not ("LabFontNative" -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class LabFontNative {
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
    public static extern int AddFontResourceW(string lpszFilename);
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
"@ -ErrorAction SilentlyContinue
        }
        [void][LabFontNative]::AddFontResourceW($destPath)
        return (Test-Path $destPath -PathType Leaf)
    } catch {
        # 非管理员降级到当前用户字体目录
        try {
            $userFonts = Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Fonts"
            if (-not (Test-Path $userFonts)) { New-Item -ItemType Directory -Path $userFonts -Force | Out-Null }
            $uDest = Join-Path $userFonts $fileName
            Copy-Item -Path $FontFilePath -Destination $uDest -Force -ErrorAction Stop
            Set-ItemProperty -Path "HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts" -Name "$baseName (TrueType)" -Value $uDest -Type String -Force -ErrorAction SilentlyContinue
            return (Test-Path $uDest -PathType Leaf)
        } catch {
            return $false
        }
    }
}

# ==============================================================================
# 各组件动态最新下载地址解析器
# ==============================================================================

function Resolve-Aria2Urls {
    param($MirrorContext)
    # C3: ZIP 组件钉死版本，不追 latest；信任锚是配置 SHA256 或内含 exe 签名+发布者，
    # 第三方 GitHub 代理只作传输。升级版本时必须同步更新 config 的 componentSha256。
    $rawUrl = "https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-win-64bit-build1.zip"
    return (Expand-GitHubMirrorUrls -RawGitHubUrl $rawUrl -MirrorContext $MirrorContext)
}

function Resolve-DotNet8DesktopUrls {
    $urls = [System.Collections.Generic.List[string]]::new()
    try {
        $meta = Get-HttpJson -Url "https://dotnetcli.blob.core.windows.net/dotnet/release-metadata/8.0/releases.json" -TimeoutSec 10
        if ($meta -and $meta.releases) {
            $latest = $meta.releases | Select-Object -First 1
            if ($latest -and $latest.windowsdesktop -and $latest.windowsdesktop.files) {
                $file = $latest.windowsdesktop.files | Where-Object { $_.rid -eq "win-x64" -and $_.name -like "*.exe" } | Select-Object -First 1
                if ($file -and $file.url) {
                    $urls.Add($file.url)
                }
            }
        }
    } catch {}
    # 稳定直链兜底
    $urls.Add("https://aka.ms/dotnet/8.0/windowsdesktop-runtime-win-x64.exe")
    return $urls.ToArray()
}

function Resolve-JetBrainsMonoUrls {
    param($MirrorContext)
    $rawUrl = "https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip"
    return (Expand-GitHubMirrorUrls -RawGitHubUrl $rawUrl -MirrorContext $MirrorContext)
}

function Resolve-TrafficMonitorUrls {
    param($MirrorContext)
    $rawUrl = "https://github.com/zhongyang219/TrafficMonitor/releases/download/V1.85.1/TrafficMonitor_V1.85.1_x64_Lite.zip"
    return (Expand-GitHubMirrorUrls -RawGitHubUrl $rawUrl -MirrorContext $MirrorContext)
}

function Resolve-7ZipUrls {
    # 钉死 24.09 与 config componentSha256.7zip 对应；升级版本必须同步更新哈希。
    return @("https://www.7-zip.org/a/7z2409-x64.exe")
}

function Resolve-GitUrls {
    param($MirrorContext)
    $urls = [System.Collections.Generic.List[string]]::new()

    if ($MirrorContext.UseDomesticMirror -and $MirrorContext.NpmMirrorAvailable) {
        try {
            $dirs = Get-HttpJson -Url "https://registry.npmmirror.com/-/binary/git-for-windows/" -TimeoutSec 8
            if ($dirs) {
                $latestDir = $dirs |
                    Where-Object { $_.type -eq "dir" -and $_.name -match '^v2\.\d+\.\d+\.windows\.\d+/$' } |
                    Sort-Object -Property date -Descending |
                    Select-Object -First 1
                if ($latestDir -and $latestDir.url) {
                    $files = Get-HttpJson -Url $latestDir.url -TimeoutSec 8
                    $exe = $files | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
                    if ($exe -and $exe.url) { $urls.Add($exe.url) }
                }
            }
        } catch {}
    }

    try {
        $rel = Get-HttpJson -Url "https://api.github.com/repos/git-for-windows/git/releases/latest" -TimeoutSec 8
        if ($rel -and $rel.assets) {
            $asset = $rel.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
            if ($asset -and $asset.browser_download_url) { $urls.Add($asset.browser_download_url) }
        }
    } catch {}

    $urls.Add("https://registry.npmmirror.com/-/binary/git-for-windows/v2.47.1.windows.1/Git-2.47.1-64-bit.exe")
    $urls.Add("https://registry.npmmirror.com/-/binary/git-for-windows/v2.46.0.windows.1/Git-2.46.0-64-bit.exe")
    return $urls.ToArray()
}

function Resolve-EverythingUrls {
    $urls = [System.Collections.Generic.List[string]]::new()
    try {
        $html = Get-HttpText -Url "https://www.voidtools.com/zh-cn/downloads/" -TimeoutSec 8
        if ($html -and $html -match 'href="(/Everything-[\d\.]+\.x64-Setup\.exe)"') {
            $urls.Add("https://www.voidtools.com$($Matches[1])")
        }
    } catch {}
    $urls.Add("https://www.voidtools.com/Everything-1.4.1.1026.x64-Setup.exe")
    $urls.Add("https://www.voidtools.com/Everything-1.4.1.1024.x64-Setup.exe")
    return $urls.ToArray()
}

function Resolve-SnipasteUrls {
    # 钉死 2.11.3 官方归档与 config componentSha256.snipaste 对应，不再走动态/beta 地址。
    return @("https://download.snipaste.com/archives/Snipaste-2.11.3-x64.zip")
}

function Resolve-VsCodeUrls {
    param($MirrorContext)
    $urls = [System.Collections.Generic.List[string]]::new()
    try {
        $meta = Get-HttpJson -Url "https://update.code.visualstudio.com/api/update/win32-x64-user/stable/latest" -TimeoutSec 8
        if ($meta -and $meta.url) {
            $urls.Add([string]$meta.url)
        }
    } catch {}
    $urls.Add("https://update.code.visualstudio.com/latest/win32-x64-user/stable")
    return $urls.ToArray()
}

function Test-VcRedistInstalled {
    try {
        $reg = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64" -ErrorAction SilentlyContinue
        if ($reg -and $reg.Installed -eq 1 -and $reg.Major -ge 14 -and $reg.Minor -ge 30) {
            return $true
        }
    } catch {}
    return $false
}

function Find-VsCodeCmd {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Microsoft VS Code\bin\code.cmd"),
        "C:\Program Files\Microsoft VS Code\bin\code.cmd",
        "C:\Program Files (x86)\Microsoft VS Code\bin\code.cmd"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    Update-SessionPath
    $cmd = Get-Command "code.cmd" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Initialize-GitDeveloperConfig {
    Update-SessionPath
    $gitExe = Get-Command "git.exe" -ErrorAction SilentlyContinue
    if (-not $gitExe -and (Test-Path "C:\Program Files\Git\cmd\git.exe")) {
        $gitExe = Get-Item "C:\Program Files\Git\cmd\git.exe"
    }
    if (-not $gitExe) {
        [void](Add-LabItemResult -Category "软件配置" -Name "Git 全局配置" -Status "Skipped" -Reason "未找到 git.exe")
        return
    }

    try {
        $gitPath = if ($gitExe.Source) { $gitExe.Source } else { $gitExe.FullName }
        & $gitPath config --global core.longpaths true 2>$null
        & $gitPath config --global core.quotepath false 2>$null
        & $gitPath config --global init.defaultBranch main 2>$null
        & $gitPath config --global color.ui auto 2>$null
        & $gitPath config --global http.postBuffer 524288000 2>$null
        # 极客高效命令别名
        & $gitPath config --global alias.st "status -sb" 2>$null
        & $gitPath config --global alias.co "checkout" 2>$null
        & $gitPath config --global alias.br "branch" 2>$null
        & $gitPath config --global alias.lg "log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset' --abbrev-commit" 2>$null
        Write-LabLog "Git 极客全局配置已就绪（长路径、中文不乱码、别名 git st / git lg）" "OK"
        [void](Add-LabItemResult -Category "软件配置" -Name "Git 全局配置" -Status "Success" -Reason "已写入长路径、中文路径和常用别名")
    } catch {
        [void](Add-LabItemResult -Category "软件配置" -Name "Git 全局配置" -Status "Failed" -Reason $_.Exception.Message)
    }
}

function Initialize-VsCodeConfigAndExtensions {
    param(
        $Config,
        [string]$CacheDir
    )

    $codeCmd = Find-VsCodeCmd
    if (-not $codeCmd) {
        Write-LabLog "未找到 VS Code 命令行工具 code.cmd，跳过插件安装" "WARN"
        [void](Add-LabItemResult -Category "VS Code 插件" -Name "全部插件" -Status "Skipped" -Reason "未找到 code.cmd")
        return
    }

    try {
        $userDir = Join-Path $env:APPDATA "Code\User"
        if (-not (Test-Path $userDir)) { New-Item -ItemType Directory -Path $userDir -Force | Out-Null }

        $settingsFile = Join-Path $userDir "settings.json"
        if (-not (Test-Path $settingsFile)) {
            $defaultSettings = [ordered]@{
                "editor.fontFamily"                         = "'JetBrains Mono', 'Cascadia Code', Consolas, 'Microsoft YaHei', monospace"
                "editor.fontLigatures"                      = $true
                "editor.fontSize"                           = 15
                "editor.lineHeight"                         = 24
                "editor.tabSize"                            = 4
                "editor.wordWrap"                           = "on"
                "editor.formatOnSave"                       = $true
                "editor.smoothScrolling"                    = $true
                "editor.cursorBlinking"                     = "smooth"
                "editor.cursorSmoothCaretAnimation"         = "on"
                "editor.bracketPairColorization.enabled"    = $true
                "editor.guides.bracketPairs"                = "active"
                "editor.stickyScroll.enabled"               = $true
                "terminal.integrated.fontFamily"            = "'JetBrains Mono', Consolas, monospace"
                "terminal.integrated.fontSize"              = 14
                "files.autoSave"                            = "afterDelay"
                "files.autoSaveDelay"                       = 1000
                "workbench.colorTheme"                      = "One Dark Pro"
                "workbench.iconTheme"                       = "material-icon-theme"
                "workbench.list.smoothScrolling"            = $true
                "explorer.confirmDelete"                    = $false
                "explorer.confirmDragAndDrop"               = $false
                "security.workspace.trust.enabled"          = $false
                "telemetry.telemetryLevel"                  = "off"
                "code-runner.runInTerminal"                 = $true
                "code-runner.saveFileBeforeRun"             = $true
            }
            $defaultSettings | ConvertTo-Json -Depth 4 | Out-File -FilePath $settingsFile -Encoding UTF8
            Write-LabLog "已写入 VS Code 满配开发者配置（JetBrains Mono 连字、One Dark Pro、平滑滚动、自动保存）" "OK"
        }

        $argvFile = Join-Path $env:USERPROFILE ".vscode\argv.json"
        $argvDir = Split-Path $argvFile -Parent
        if (-not (Test-Path $argvDir)) { New-Item -ItemType Directory -Path $argvDir -Force | Out-Null }
        if (-not (Test-Path $argvFile)) {
            '{"locale": "zh-cn", "enable-crash-reporter": false}' | Out-File -FilePath $argvFile -Encoding UTF8
        }
    } catch {
        Write-LabLog "初始化 VS Code 配置文件失败: $($_.Exception.Message)" "WARN"
        [void](Add-LabItemResult -Category "软件配置" -Name "VS Code 配置" -Status "Failed" -Reason $_.Exception.Message)
    }

    $extTargetDir = Join-Path $env:USERPROFILE ".vscode\extensions"
    $extCacheDir = Join-Path $CacheDir "vscode-extensions"
    $enabledExts = @($Config.vscodeExtensions | Where-Object { $_.enabled })
    if ($enabledExts.Count -eq 0) { return }

    if ($Config.settings.enableVsCodeExtensionCache -and (Test-Path (Join-Path $extCacheDir "extensions.json"))) {
        Write-LabLog " 检测到本地 VS Code 插件离线包，正在执行 2 秒极速还原..." "OK"
        try {
            if (-not (Test-Path $extTargetDir)) { New-Item -ItemType Directory -Path $extTargetDir -Force | Out-Null }
            & robocopy $extCacheDir $extTargetDir /E /NFL /NDL /NJH /NJS /NC /NS /NP /MT:8 | Out-Null
            if ($LASTEXITCODE -ge 8) { throw "robocopy 恢复扩展缓存失败，退出码 $LASTEXITCODE" }
            $jsonPath = Join-Path $extTargetDir "extensions.json"
            if (Test-Path $jsonPath) {
                $raw = Get-Content -Path $jsonPath -Raw -Encoding UTF8
                $currentUserEscaped = ($env:USERPROFILE -replace '\\', '/').TrimEnd('/')
                $rawUpdated = [regex]::Replace($raw, '[A-Za-z]:/Users/[^/"]+/(?=\.vscode/extensions/)', "$currentUserEscaped/")
                $rawUpdated | Out-File -FilePath $jsonPath -Encoding UTF8
            }
            $script:LabStats.CacheHits++
            $restoredList = @(& $codeCmd --list-extensions 2>$null)
            foreach ($ext in $enabledExts) {
                if ($restoredList -contains $ext.id) {
                    [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Success" -Reason "离线缓存恢复后已验证")
                } else {
                    [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Failed" -Reason "离线缓存恢复后未在扩展列表中检测到")
                }
            }
            Write-LabLog "VS Code 插件离线缓存恢复完成并已逐项验证" "OK"
            return
        } catch {
            Write-LabLog "本地插件缓存恢复异常，转为在线安装: $($_.Exception.Message)" "WARN"
        }
    }

    Write-LabLog "开始批量安装 $($enabledExts.Count) 个精选 VS Code 高颜值/高效率插件..." "INFO"
    $installedList = @()
    try { $installedList = & $codeCmd --list-extensions 2>$null } catch {}

    $okCount = 0
    foreach ($ext in $enabledExts) {
        if ($installedList -contains $ext.id) {
            Write-LabLog "插件已存在，跳过: $($ext.name)" "INFO"
            [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Skipped" -Reason "已安装")
            $okCount++
            continue
        }
        Write-LabLog "正在安装插件: $($ext.name) ($($ext.id))..." "INFO"
        try {
            $proc = Start-Process -FilePath $codeCmd -ArgumentList @("--install-extension", $ext.id, "--force") -NoNewWindow -Wait -PassThru
            $afterList = @(& $codeCmd --list-extensions 2>$null)
            if ($proc.ExitCode -eq 0 -and $afterList -contains $ext.id) {
                Write-LabLog "插件安装成功: $($ext.name)" "OK"
                [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Success" -Reason "安装后已在扩展列表中验证")
                $okCount++
            } else {
                Write-LabLog "插件安装失败 ($($proc.ExitCode)): $($ext.name)" "WARN"
                [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Failed" -Reason "退出码 $($proc.ExitCode)，安装后未验证到扩展")
            }
        } catch {
            Write-LabLog "插件安装异常 ($($ext.name)): $($_.Exception.Message)" "WARN"
            [void](Add-LabItemResult -Category "VS Code 插件" -Name $ext.name -Status "Failed" -Reason $_.Exception.Message)
        }
    }

    if ($Config.settings.enableVsCodeExtensionCache -and $okCount -eq $enabledExts.Count -and (Test-Path $extTargetDir)) {
        Write-LabLog "正在将全部已装插件同步缓存至 cache\vscode-extensions（下次还原可 2 秒恢复）..." "INFO"
        try {
            if (-not (Test-Path $extCacheDir)) { New-Item -ItemType Directory -Path $extCacheDir -Force | Out-Null }
            & robocopy $extTargetDir $extCacheDir /MIR /NFL /NDL /NJH /NJS /NC /NS /NP /MT:8 | Out-Null
            if ($LASTEXITCODE -ge 8) { throw "robocopy 更新扩展缓存失败，退出码 $LASTEXITCODE" }
            Write-LabLog "VS Code 插件离线缓存包制作完成！" "OK"
        } catch {
            Write-LabLog "VS Code 插件缓存更新失败：$($_.Exception.Message)" "WARN"
        }
    }
}


function Get-LabExpectedPublishers {
    param([string]$Id)
    switch ($Id) {
        "vcredist_x64" { return @('DN:CN=Microsoft Corporation;O=Microsoft Corporation') }
        "vcredist_x86" { return @('DN:CN=Microsoft Corporation;O=Microsoft Corporation') }
        "dotnet8_desktop" { return @('DN:CN=Microsoft Corporation;O=Microsoft Corporation', 'DN:CN=.NET;O=Microsoft Corporation') }
        "webview2" { return @('DN:CN=Microsoft Corporation;O=Microsoft Corporation') }
        "vscode" { return @('DN:CN=Microsoft Corporation;O=Microsoft Corporation') }
        # 7-Zip 官方安装包无 Authenticode 签名，不做发布者校验；信任锚是钉死版本 SHA256。
        "git" { return @('DN:CN=Johannes Schindelin', 'DN:CN=Git for Windows', '^Johannes Schindelin$', '^Git for Windows$') }
        "everything" { return @('^voidtools(?:\s+PTY\s+LTD)?$', '^David Carpenter$') }
        "snipaste" { return @('Snipaste') }
        default { return @() }
    }
}

function Get-LabComponentSha256 {
    param($Config, [string]$Id)
    if ($Config -and $Config.settings -and $Config.settings.componentSha256) {
        $prop = $Config.settings.componentSha256.PSObject.Properties[$Id]
        if ($prop -and [string]$prop.Value -match '^[0-9A-Fa-f]{64}$') {
            return ([string]$prop.Value).ToUpperInvariant()
        }
    }
    return ""
}

function Test-LabZipComponentTrust {
    # C3: 无可核实钉死哈希时不编造。ZIP 组件自动执行/安装前必须满足其一：
    #  (a) config.settings.componentSha256.<id> 提供官方 SHA256 且与压缩包一致；或
    #  (b) 解压出的内含 exe 带有效 Authenticode 签名且发布者匹配期望名单。
    # 两者都不满足时拒绝自动执行/启动/入 PATH，并明确提示补哈希。
    param(
        $Config,
        [string]$Id,
        [string]$ArchivePath,
        [string]$InnerExePath = ""
    )
    $expectedHash = Get-LabComponentSha256 -Config $Config -Id $Id
    if ($expectedHash) {
        if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) {
            return [PSCustomObject]@{ Trusted = $false; Reason = "压缩包不存在，无法核对配置 SHA256：$ArchivePath" }
        }
        $actual = (Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($actual -ieq $expectedHash) {
            return [PSCustomObject]@{ Trusted = $true; Reason = "压缩包 SHA256 与配置钉死哈希一致" }
        }
        return [PSCustomObject]@{ Trusted = $false; Reason = "压缩包 SHA256 与配置钉死哈希不一致（期望 $expectedHash，实际 $actual），拒绝执行" }
    }
    if ($InnerExePath -and (Test-Path -LiteralPath $InnerExePath -PathType Leaf)) {
        $publishers = @(Get-LabExpectedPublishers -Id $Id)
        if ($publishers.Count -gt 0) {
            $verify = Get-LabFileVerification -FilePath $InnerExePath -RequireValidSignature -ExpectedPublisherPatterns $publishers
            if ($verify.Valid) {
                return [PSCustomObject]@{ Trusted = $true; Reason = "内含 exe 签名有效且发布者匹配：$($verify.Signer)" }
            }
            return [PSCustomObject]@{ Trusted = $false; Reason = "未配置 componentSha256.$Id，且内含 exe 签名/发布者校验未通过（$($verify.Reason)）。请从官方渠道核对该版本 ZIP 的 SHA256 后填入 config.json 的 settings.componentSha256.$Id，再重试；在此之前拒绝自动执行" }
        }
    }
    return [PSCustomObject]@{ Trusted = $false; Reason = "未配置 componentSha256.$Id，且无可校验的内含 exe 签名/发布者。请从官方渠道核对该版本 ZIP 的 SHA256 后填入 config.json 的 settings.componentSha256.$Id，再重试；在此之前拒绝自动执行/安装" }
}

function Test-LabCacheReady {
    param(
        [string]$FilePath,
        [int64]$MinSizeBytes = 102400,
        [switch]$RequireValidSignature,
        [switch]$RefreshCache,
        [string]$ExpectedSha256 = "",
        [string[]]$ExpectedPublisherPatterns = @()
    )
    if ($RefreshCache -or $script:LabRefreshCache) { return $false }
    $verify = Get-LabFileVerification -FilePath $FilePath -MinSizeBytes $MinSizeBytes -RequireValidSignature:$RequireValidSignature -ExpectedSha256 $ExpectedSha256 -ExpectedPublisherPatterns $ExpectedPublisherPatterns
    return $verify.Valid
}

function Get-SoftwareComponentDescriptorCore {
    param(
        [string]$Id,
        [string]$CacheDir,
        [string]$ToolsDir,
        $MirrorContext
    )
    switch ($Id) {
        "vcredist_x64" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-VcRedistInstalled)
                OutFile          = (Join-Path $CacheDir "VC_redist.x64.exe")
                MinSizeBytes     = [int64]10485760
                Resolver         = { @("https://aka.ms/vs/17/release/vc_redist.x64.exe") }
            }
        }
        "vcredist_x86" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-VcRedistX86Installed)
                OutFile          = (Join-Path $CacheDir "VC_redist.x86.exe")
                MinSizeBytes     = [int64]8388608
                Resolver         = { @("https://aka.ms/vs/17/release/vc_redist.x86.exe") }
            }
        }
        "dotnet8_desktop" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-DotNet8DesktopInstalled)
                OutFile          = (Join-Path $CacheDir "windowsdesktop-runtime-8-win-x64.exe")
                MinSizeBytes     = [int64]30000000
                Resolver         = { Resolve-DotNet8DesktopUrls }
            }
        }
        "webview2" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-WebView2Installed)
                OutFile          = (Join-Path $CacheDir "MicrosoftEdgeWebview2Setup.exe")
                MinSizeBytes     = [int64]500000
                Resolver         = { @("https://go.microsoft.com/fwlink/p/?LinkId=2124703") }
            }
        }
        "jetbrains_mono" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-JetBrainsMonoInstalled)
                OutFile          = (Join-Path $CacheDir "JetBrainsMono.zip")
                MinSizeBytes     = [int64]1000000
                Resolver         = { Resolve-JetBrainsMonoUrls -MirrorContext $MirrorContext }
            }
        }
        "7zip" {
            return [PSCustomObject]@{
                AlreadyInstalled = ((Test-Path "C:\Program Files\7-Zip\7z.exe") -or [bool](Get-Command "7z" -ErrorAction SilentlyContinue))
                OutFile          = (Join-Path $CacheDir "7z-x64.exe")
                MinSizeBytes     = [int64]1048576
                Resolver         = { Resolve-7ZipUrls }
            }
        }
        "git" {
            return [PSCustomObject]@{
                AlreadyInstalled = ((Test-Path "C:\Program Files\Git\cmd\git.exe") -or [bool](Get-Command "git" -ErrorAction SilentlyContinue))
                OutFile          = (Join-Path $CacheDir "Git-64-bit.exe")
                MinSizeBytes     = [int64]30000000
                Resolver         = { Resolve-GitUrls -MirrorContext $MirrorContext }
            }
        }
        "everything" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-Path "C:\Program Files\Everything\Everything.exe")
                OutFile          = (Join-Path $CacheDir "Everything-x64-Setup.exe")
                MinSizeBytes     = [int64]1048576
                Resolver         = { Resolve-EverythingUrls }
            }
        }
        "snipaste" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-Path (Join-Path $ToolsDir "Snipaste\Snipaste.exe"))
                OutFile          = (Join-Path $CacheDir "Snipaste-x64.zip")
                MinSizeBytes     = [int64]8000000
                Resolver         = { Resolve-SnipasteUrls }
            }
        }
        "trafficmonitor" {
            return [PSCustomObject]@{
                AlreadyInstalled = (Test-Path (Join-Path $ToolsDir "TrafficMonitor\TrafficMonitor.exe"))
                OutFile          = (Join-Path $CacheDir "TrafficMonitor-x64.zip")
                MinSizeBytes     = [int64]1000000
                Resolver         = { Resolve-TrafficMonitorUrls -MirrorContext $MirrorContext }
            }
        }
        "vscode" {
            return [PSCustomObject]@{
                AlreadyInstalled = [bool](Find-VsCodeCmd)
                OutFile          = (Join-Path $CacheDir "VSCodeUserSetup-x64.exe")
                MinSizeBytes     = [int64]60000000
                Resolver         = { Resolve-VsCodeUrls -MirrorContext $MirrorContext }
            }
        }
        default { return $null }
    }
}

function Get-SoftwareComponentDescriptor {
    param(
        [string]$Id,
        [string]$CacheDir,
        [string]$ToolsDir,
        $MirrorContext,
        $Config = $null
    )
    $desc = Get-SoftwareComponentDescriptorCore -Id $Id -CacheDir $CacheDir -ToolsDir $ToolsDir -MirrorContext $MirrorContext
    if ($desc) {
        $signedIds = @("vcredist_x64", "vcredist_x86", "dotnet8_desktop", "webview2", "git", "everything", "vscode")
        $desc | Add-Member -NotePropertyName RequireValidSignature -NotePropertyValue ($Id -in $signedIds) -Force
        $desc | Add-Member -NotePropertyName Id -NotePropertyValue $Id -Force
        $desc | Add-Member -NotePropertyName ExpectedSha256 -NotePropertyValue (Get-LabComponentSha256 -Config $Config -Id $Id) -Force
        $desc | Add-Member -NotePropertyName ExpectedPublisherPatterns -NotePropertyValue @(Get-LabExpectedPublishers -Id $Id) -Force
    }
    return $desc
}

function Start-LabPrefetchPipeline {
    param(
        [array]$Queue,
        [string]$Aria2Exe,
        [int]$TimeoutSec = 180
    )
    if (-not $Queue -or $Queue.Count -lt 2) { return $null }

    $fileStates = [hashtable]::Synchronized(@{})
    foreach ($job in $Queue) {
        $fileStates[([string]$job.OutFile).ToLowerInvariant()] = "Queued"
    }
    $state = [hashtable]::Synchronized(@{
        Cancel         = $false
        ActiveFile     = ""
        CompletedFiles = [hashtable]::Synchronized(@{})
        FileStates     = $fileStates
        Errors         = [hashtable]::Synchronized(@{})
        Done           = $false
    })

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs

    $bgScript = {
        param($QueueItems, $Aria2Path, $Timeout, $SharedState, $ProxyUrl)

        function Test-HeaderLocal {
            param([string]$P, [string]$RealOut)
            if (-not (Test-Path $P -PathType Leaf)) { return $false }
            try {
                $ext = ([System.IO.Path]::GetExtension($RealOut)).ToLowerInvariant()
                if ($ext -notin @(".exe", ".zip", ".msi")) { return $true }
                $buf = New-Object byte[] 4
                $fs = [System.IO.File]::OpenRead($P)
                try { $r = $fs.Read($buf, 0, 4) } finally { $fs.Close() }
                if ($r -lt 4) { return $false }
                if ($ext -eq ".exe") { return ($buf[0] -eq 0x4D -and $buf[1] -eq 0x5A) }
                if ($ext -eq ".zip") { return ($buf[0] -eq 0x50 -and $buf[1] -eq 0x4B) }
                if ($ext -eq ".msi") { return ($buf[0] -eq 0xD0 -and $buf[1] -eq 0xCF -and $buf[2] -eq 0x11 -and $buf[3] -eq 0xE0) }
                return $true
            } catch { return $false }
        }

        if (-not [string]::IsNullOrWhiteSpace($ProxyUrl)) {
            $env:HTTPS_PROXY = $ProxyUrl
            $env:HTTP_PROXY = $ProxyUrl
        }
        $curlPath = Join-Path $env:SystemRoot "System32\curl.exe"
        $hasCurl = Test-Path $curlPath
        $hasAria = (-not [string]::IsNullOrWhiteSpace($Aria2Path) -and (Test-Path $Aria2Path))

        foreach ($job in $QueueItems) {
            if ($SharedState.Cancel) { break }
            $outFile = [string]$job.OutFile
            $minSize = [int64]$job.MinSizeBytes
            if ((Test-Path $outFile) -and ((Get-Item $outFile -ErrorAction SilentlyContinue).Length -ge $minSize) -and (Test-HeaderLocal -P $outFile -RealOut $outFile)) {
                $SharedState.CompletedFiles[$outFile.ToLowerInvariant()] = $true
                $SharedState.FileStates[$outFile.ToLowerInvariant()] = "Done"
                continue
            }

            $SharedState.ActiveFile = $outFile
            $SharedState.FileStates[$outFile.ToLowerInvariant()] = "Downloading"
            $tmp = "$outFile.prefetching"
            $downloaded = $false

            foreach ($u in $job.Urls) {
                if ($SharedState.Cancel) { break }
                if ([string]::IsNullOrWhiteSpace($u)) { continue }
                try {
                    if ($hasAria -and $minSize -ge 5000000) {
                        $aName = Split-Path $tmp -Leaf
                        $aDir = Split-Path $tmp -Parent
                        & $Aria2Path -x 8 -s 8 -k 1M --continue=true --auto-file-renaming=false --allow-overwrite=true --connect-timeout=12 --timeout=25 --max-tries=2 --summary-interval=0 --console-log-level=error --user-agent=LabBoost/4.4 -d $aDir -o $aName $u 2>$null | Out-Null
                        if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp) -and ((Get-Item $tmp).Length -ge $minSize) -and (Test-HeaderLocal -P $tmp -RealOut $outFile)) {
                            Move-Item -Path $tmp -Destination $outFile -Force -ErrorAction Stop
                            if (Test-Path "$tmp.aria2") { Remove-Item "$tmp.aria2" -Force -ErrorAction SilentlyContinue }
                            $downloaded = $true
                            break
                        }
                        if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
                        if (Test-Path "$tmp.aria2") { Remove-Item "$tmp.aria2" -Force -ErrorAction SilentlyContinue }
                    }
                    if (-not $downloaded -and $hasCurl -and -not $SharedState.Cancel) {
                        & $curlPath -L -s --fail --ssl-no-revoke --connect-timeout 12 --max-time $Timeout -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/4.4" -o $tmp $u 2>$null | Out-Null
                        if ($LASTEXITCODE -eq 0 -and (Test-Path $tmp) -and ((Get-Item $tmp).Length -ge $minSize) -and (Test-HeaderLocal -P $tmp -RealOut $outFile)) {
                            Move-Item -Path $tmp -Destination $outFile -Force -ErrorAction Stop
                            $downloaded = $true
                            break
                        }
                        if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
                    }
                } catch {
                    if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
                }
            }

            if ($downloaded) {
                $SharedState.CompletedFiles[$outFile.ToLowerInvariant()] = $true
                $SharedState.FileStates[$outFile.ToLowerInvariant()] = "Done"
            } else {
                $SharedState.FileStates[$outFile.ToLowerInvariant()] = "Failed"
                $SharedState.Errors[$outFile.ToLowerInvariant()] = "预取下载或校验失败，主线程将重新尝试"
            }
            $SharedState.ActiveFile = ""
        }
        $SharedState.Done = $true
    }

    $proxyUrl = ""
    if (Get-Command "Get-LabProxyForDownload" -ErrorAction SilentlyContinue) {
        $proxyInfo = Get-LabProxyForDownload
        if ($proxyInfo.Enabled) { $proxyUrl = $proxyInfo.Url }
    }
    [void]$ps.AddScript($bgScript).AddArgument($Queue).AddArgument($Aria2Exe).AddArgument($TimeoutSec).AddArgument($state).AddArgument($proxyUrl)
    $handle = $ps.BeginInvoke()

    return [PSCustomObject]@{
        Runspace = $rs
        PowerShell = $ps
        AsyncHandle = $handle
        State = $state
    }
}

function Wait-LabPrefetchFile {
    param(
        [string]$OutFile,
        $PrefetchCtx,
        [int]$MaxWaitSec = 120
    )
    if (-not $PrefetchCtx -or -not $PrefetchCtx.State) { return }
    $key = $OutFile.ToLowerInvariant()
    if (-not $PrefetchCtx.State.FileStates.ContainsKey($key)) { return }
    $waited = 0.0
    $logged = $false
    while ($true) {
        $state = [string]$PrefetchCtx.State.FileStates[$key]
        if ($state -in @("Done", "Failed")) {
            if ($state -eq "Failed") {
                Write-LabLog "后台预取失败，主线程将重新下载：$OutFile" "WARN"
            }
            return
        }
        if ($PrefetchCtx.State.Done) {
            Write-LabLog "后台预取已结束但目标未完成，主线程将重新下载：$OutFile" "WARN"
            return
        }
        if (-not $logged) {
            Write-LabLog "后台预取正在处理该安装包，等待其进入完成/失败终态..." "INFO"
            $logged = $true
        }
        if ($waited -ge $MaxWaitSec) {
            Write-LabLog "等待后台预取超时，主线程将接管下载：$OutFile" "WARN"
            return
        }
        Start-Sleep -Milliseconds 400
        $waited += 0.4
    }
}

function Stop-LabPrefetchPipeline {
    param($PrefetchCtx)
    if (-not $PrefetchCtx) { return }
    try {
        $PrefetchCtx.State.Cancel = $true
        if ($PrefetchCtx.PowerShell) {
            try { $PrefetchCtx.PowerShell.Stop() } catch {}
            try { $PrefetchCtx.PowerShell.Dispose() } catch {}
        }
        if ($PrefetchCtx.Runspace) {
            try { $PrefetchCtx.Runspace.Close() } catch {}
            try { $PrefetchCtx.Runspace.Dispose() } catch {}
        }
    } catch {}
}

function Invoke-SoftwareInstallation {
    param(
        [Parameter(Mandatory = $true)]
        $Config,
        [Parameter(Mandatory = $true)]
        $MirrorContext,
        [Parameter(Mandatory = $true)]
        [string]$CacheDir,
        [switch]$DownloadOnly,
        [switch]$RefreshCache,
        [string[]]$OnlyIds = @()
    )

    if ($DownloadOnly) {
        Write-LabLog "离线预下载模式 : 将全部组件与安装包高速下载至 U 盘/本地缓存 ($CacheDir)" "STEP"
    } else {
        Write-LabLog "阶段 3/5 : 补齐机房缺失底层运行库/编程字体 + 边下边装极速部署开发套件" "STEP"
    }

    if (-not (Test-Path $CacheDir)) {
        New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null
    }

    $timeoutSec = if ($Config.settings.downloadTimeoutSec) { [int]$Config.settings.downloadTimeoutSec } else { 180 }
    $retryCount = if ($Config.settings.downloadRetryCount) { [int]$Config.settings.downloadRetryCount } else { 2 }
    $toolsDir = if ($Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $forceRefresh = ($RefreshCache -or $script:LabRefreshCache)

    # 预置 aria2c 不无条件信任：签名+发布者校验通过才激活为下载引擎，否则用 curl。
    $preAria2 = Join-Path $toolsDir "aria2\aria2c.exe"
    if ($Config.settings.enableAria2Acceleration -and (Test-Path -LiteralPath $preAria2)) {
        $preTrust = Test-LabZipComponentTrust -Config $Config -Id "aria2" -ArchivePath (Join-Path $CacheDir "aria2-win64.zip") -InnerExePath $preAria2
        if ($preTrust.Trusted) {
            $script:LabAria2Exe = $preAria2
        } else {
            Write-LabLog "预置 aria2c 未通过信任校验，不激活为下载引擎，改用 curl：$($preTrust.Reason)" "WARN"
        }
    }

    $enabledSoft = @($Config.software | Where-Object { $_.enabled })
    if ($OnlyIds -and $OnlyIds.Count -gt 0) {
        $enabledSoft = @($enabledSoft | Where-Object { $_.id -in $OnlyIds })
    }
    $requireSignature = $true
    if ($null -ne $Config.settings.verifyAuthenticode) {
        $requireSignature = [bool]$Config.settings.verifyAuthenticode
    }
    $idx = 0
    $prefetchCtx = $null
    $prefetchStarted = $false
    $resolvedUrlCache = @{}

    try {
    foreach ($item in $enabledSoft) {
        $idx++
        Write-Host ""
        Write-LabLog "处理组件 $idx/$($enabledSoft.Count) · $($item.name)" "STEP"
        Write-Host "  [$idx/$($enabledSoft.Count)] 处理组件: $($item.name) — $($item.description)" -ForegroundColor Magenta

        # 在处理完 aria2 后（或第一个非 aria2 组件前），若非 DownloadOnly 且存在多个未命中缓存的待装包，自动启动后台异步预取流水线
        if (-not $DownloadOnly -and $Config.settings.enablePrefetchPipeline -and -not $prefetchStarted -and $item.id -ne "aria2") {
            $prefetchStarted = $true
            $pfQueue = [System.Collections.Generic.List[PSCustomObject]]::new()
            $remainingItems = $enabledSoft | Where-Object { $_.id -ne "aria2" }
            foreach ($rem in $remainingItems) {
              try {
                $desc = Get-SoftwareComponentDescriptor -Id $rem.id -CacheDir $CacheDir -ToolsDir $toolsDir -MirrorContext $MirrorContext -Config $Config
                if (-not $desc) { continue }
                if ($desc.AlreadyInstalled) { continue }
                if (-not (Test-LabCacheReady -FilePath $desc.OutFile -MinSizeBytes $desc.MinSizeBytes -RefreshCache:$forceRefresh -ExpectedSha256 $desc.ExpectedSha256 -ExpectedPublisherPatterns $desc.ExpectedPublisherPatterns)) {
                    $uList = & $desc.Resolver
                    $resolvedUrlCache[$rem.id] = $uList
                    # 跳过队列首项（主线程马上就要下载首项，后台从第 2 个待装包开始超前预取，零冲突最大化并行！）
                    $pfQueue.Add([PSCustomObject]@{
                        Id           = $rem.id
                        OutFile      = $desc.OutFile
                        MinSizeBytes = $desc.MinSizeBytes
                        RequireValidSignature = [bool]$desc.RequireValidSignature
                        Urls         = $uList
                    })
                }
              } catch {
                Write-LabLog "预取队列构建跳过 [$($rem.name)]：$($_.Exception.Message)" "WARN"
              }
            }
            if ($pfQueue.Count -ge 2) {
                # 后台线程从索引 1 开始超前预取后续组件，主线程处理索引 0，实现真正“边装当前、边下后续”
                $bgItems = @($pfQueue | Select-Object -Skip 1)
                if ($bgItems.Count -ge 1) {
                    $prefetchCtx = Start-LabPrefetchPipeline -Queue $bgItems -Aria2Exe $script:LabAria2Exe -TimeoutSec $timeoutSec
                    if ($prefetchCtx) {
                        Write-LabLog " 已开启“边下边装”后台异步预取流水线：后台将超前拉取后续 $($bgItems.Count) 个安装包！" "OK"
                    }
                }
            }
        }

        try {
        switch ($item.id) {

            # ------------------------------------------------------------------
            # 0. Aria2c 16线程下载引擎（极速下载前置加速核）
            # ------------------------------------------------------------------
            "aria2" {
                $ariaDir = Join-Path $toolsDir "aria2"
                $ariaExe = Join-Path $ariaDir "aria2c.exe"
                if (-not $DownloadOnly -and (Test-Path -LiteralPath $ariaExe)) {
                    $existTrust = Test-LabZipComponentTrust -Config $Config -Id "aria2" -ArchivePath (Join-Path $CacheDir "aria2-win64.zip") -InnerExePath $ariaExe
                    if ($existTrust.Trusted) {
                        $script:LabAria2Exe = $ariaExe
                        Add-ToSystemPath $ariaDir
                        Write-LabLog "Aria2c 已就绪且信任校验通过（$($existTrust.Reason)）" "OK"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装且信任校验通过，跳过重装")
                    } else {
                        Write-LabLog "已存在的 aria2c 未通过信任校验，不激活、不入 PATH：$($existTrust.Reason)" "WARN"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason $existTrust.Reason)
                    }
                    break
                }
                $pkg = Join-Path $CacheDir "aria2-win64.zip"
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 1500000 -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id "aria2")) { @() } else { Resolve-Aria2Urls -MirrorContext $MirrorContext }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 1500000 -TimeoutSec 60 -RetryCount 1 -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) {
                    Write-LabLog "Aria2c 暂不可用，后续下载将使用系统内置 curl 引擎" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason ("可选加速引擎下载失败：" + $script:LabStats.LastDownloadErrors[$item.name]))
                    break
                }
                if ($DownloadOnly) {
                    # 离线预下载模式下也将 aria2c 解压至临时目录启用 16 线程加速（不改动系统 C 盘与 PATH）
                    try {
                        $tmpAriaDir = Join-Path $env:TEMP "labboost_aria2"
                        $tmpAriaExe = Join-Path $tmpAriaDir "aria2c.exe"
                        if (-not (Test-Path $tmpAriaExe)) {
                            Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpAriaDir
                            $foundTmp = Get-ChildItem -Path $tmpAriaDir -Recurse -Filter "aria2c.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
                            if ($foundTmp) { $tmpAriaExe = $foundTmp.FullName }
                        }
                        if (Test-Path -LiteralPath $tmpAriaExe) {
                            $dlTrust = Test-LabZipComponentTrust -Config $Config -Id "aria2" -ArchivePath $pkg -InnerExePath $tmpAriaExe
                            if ($dlTrust.Trusted) {
                                $script:LabAria2Exe = $tmpAriaExe
                                Write-LabLog "已临时激活 Aria2c 引擎（信任校验通过：$($dlTrust.Reason)）" "OK"
                            } else {
                                Write-LabLog "Aria2c 未通过信任校验，不激活，后续用 curl：$($dlTrust.Reason)" "WARN"
                            }
                        }
                    } catch {}
                    break
                }

                try {
                    $tmpExtract = Join-Path $CacheDir "_tmp_aria2"
                    if (Test-Path $tmpExtract) { Remove-Item $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue }
                    Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpExtract
                    $found = Get-ChildItem -Path $tmpExtract -Recurse -Filter "aria2c.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($found) {
                        $trust = Test-LabZipComponentTrust -Config $Config -Id "aria2" -ArchivePath $pkg -InnerExePath $found.FullName
                        if (-not $trust.Trusted) {
                            Write-LabLog "Aria2c 拒绝激活：$($trust.Reason)" "WARN"
                            [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason $trust.Reason)
                        } else {
                            if (-not (Test-Path $ariaDir)) { New-Item -ItemType Directory -Path $ariaDir -Force | Out-Null }
                            Copy-Item -LiteralPath $found.FullName -Destination $ariaExe -Force
                            $script:LabAria2Exe = $ariaExe
                            Add-ToSystemPath $ariaDir
                            Write-LabLog "Aria2c 已激活（信任校验通过：$($trust.Reason)）" "OK"
                            [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "信任校验通过并已部署，等待安装后复查")
                        }
                    }
                    Remove-Item $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue
                } catch {
                    Write-LabLog "部署 Aria2c 失败，自动使用 curl 继续: $($_.Exception.Message)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason "可选加速引擎部署失败：$($_.Exception.Message)")
                }
            }

            # ------------------------------------------------------------------
            # 1. VC++ 2015-2022 运行库 (x64)
            # ------------------------------------------------------------------
            "vcredist_x64" {
                if (-not $DownloadOnly -and (Test-VcRedistInstalled)) {
                    Write-LabLog "检测到 VC++ 2015-2022 (x64) 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "VC_redist.x64.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = @("https://aka.ms/vs/17/release/vc_redist.x64.exe")
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 10485760 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 $($item.name)..." "INFO"
                $p = Start-Process -FilePath $pkg -ArgumentList "/install /quiet /norestart" -Wait -PassThru
                if ($p.ExitCode -in @(0, 1638, 3010)) {
                    Write-LabLog "$($item.name) 安装成功！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "$($item.name) 返回异常代码: $($p.ExitCode)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 2. VC++ 2015-2022 运行库 (x86)
            # ------------------------------------------------------------------
            "vcredist_x86" {
                if (-not $DownloadOnly -and (Test-VcRedistX86Installed)) {
                    Write-LabLog "检测到 VC++ 2015-2022 (x86) 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "VC_redist.x86.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = @("https://aka.ms/vs/17/release/vc_redist.x86.exe")
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 8388608 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 $($item.name)..." "INFO"
                $p = Start-Process -FilePath $pkg -ArgumentList "/install /quiet /norestart" -Wait -PassThru
                if ($p.ExitCode -in @(0, 1638, 3010)) {
                    Write-LabLog "$($item.name) 安装成功！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "$($item.name) 返回异常代码: $($p.ExitCode)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 3. .NET 8 Desktop Runtime (x64)
            # ------------------------------------------------------------------
            "dotnet8_desktop" {
                if (-not $DownloadOnly -and (Test-DotNet8DesktopInstalled)) {
                    Write-LabLog "检测到 .NET 8 Desktop Runtime 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "windowsdesktop-runtime-8-win-x64.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 30000000 -RefreshCache:$forceRefresh) { @() } elseif ($resolvedUrlCache.ContainsKey("dotnet8_desktop")) { $resolvedUrlCache["dotnet8_desktop"] } else { Resolve-DotNet8DesktopUrls }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 30000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 .NET 8 Desktop Runtime..." "INFO"
                $p = Start-Process -FilePath $pkg -ArgumentList "/install /quiet /norestart" -Wait -PassThru
                if ($p.ExitCode -in @(0, 1638, 3010)) {
                    Write-LabLog ".NET 8 Desktop Runtime 安装成功！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog ".NET 8 Desktop Runtime 返回异常代码: $($p.ExitCode)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 4. Microsoft Edge WebView2 Runtime
            # ------------------------------------------------------------------
            "webview2" {
                if (-not $DownloadOnly -and (Test-WebView2Installed)) {
                    Write-LabLog "检测到 Microsoft Edge WebView2 Runtime 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "MicrosoftEdgeWebview2Setup.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = @("https://go.microsoft.com/fwlink/p/?LinkId=2124703")
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 500000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 Microsoft Edge WebView2 Runtime..." "INFO"
                $p = Start-Process -FilePath $pkg -ArgumentList "/silent /install" -Wait -PassThru
                if ($p.ExitCode -eq 0 -or (Test-WebView2Installed)) {
                    Write-LabLog "WebView2 Runtime 补齐完成！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "WebView2 Runtime 安装失败 (ExitCode=$($p.ExitCode))" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 5. JetBrains Mono 顶级编程字体（解压并热注册立即生效）
            # ------------------------------------------------------------------
            "jetbrains_mono" {
                if (-not $DownloadOnly -and (Test-JetBrainsMonoInstalled)) {
                    Write-LabLog "检测到 JetBrains Mono 编程字体已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "JetBrainsMono.zip"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 1000000 -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id "jetbrains_mono")) { @() } elseif ($resolvedUrlCache.ContainsKey("jetbrains_mono")) { $resolvedUrlCache["jetbrains_mono"] } else { Resolve-JetBrainsMonoUrls -MirrorContext $MirrorContext }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 1000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                $fontTrust = Test-LabZipComponentTrust -Config $Config -Id "jetbrains_mono" -ArchivePath $pkg
                if (-not $fontTrust.Trusted) {
                    Write-LabLog "JetBrains Mono 拒绝安装：$($fontTrust.Reason)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason $fontTrust.Reason)
                    break
                }
                Write-LabLog "正在安装并热注册 JetBrains Mono 编程字体..." "INFO"
                try {
                    $tmpFontDir = Join-Path $CacheDir "_tmp_jbmono"
                    if (Test-Path $tmpFontDir) { Remove-Item $tmpFontDir -Recurse -Force -ErrorAction SilentlyContinue }
                    Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpFontDir
                    # 精选最常用的标准字重 TTF 安装，既省时又覆盖全场景
                    $ttfFiles = Get-ChildItem -Path $tmpFontDir -Recurse -Filter "JetBrainsMono-*.ttf" -ErrorAction SilentlyContinue |
                        Where-Object { $_.FullName -notmatch 'variable' -and $_.Name -match '^(JetBrainsMono-(Regular|Bold|Italic|BoldItalic|Medium|MediumItalic|SemiBold)\.ttf)$' }
                    if (-not $ttfFiles) {
                        $ttfFiles = Get-ChildItem -Path $tmpFontDir -Recurse -Filter "*.ttf" -ErrorAction SilentlyContinue | Select-Object -First 8
                    }
                    $fontCount = 0
                    foreach ($f in $ttfFiles) {
                        if (Install-TrueTypeFontImmediate -FontFilePath $f.FullName) { $fontCount++ }
                    }
                    # 广播系统字体变更消息使编辑器立即识别
                    try {
                        $res = [UIntPtr]::Zero
                        [void][LabFontNative]::SendMessageTimeout([IntPtr]0xFFFF, 0x001D, [UIntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$res)
                    } catch {}
                    Remove-Item $tmpFontDir -Recurse -Force -ErrorAction SilentlyContinue
                    if ($fontCount -gt 0) {
                        Write-LabLog "JetBrains Mono 编程字体 ($fontCount 个字重) 已热注册并即时生效！" "OK"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                    } else {
                        throw "未找到有效 TTF 字体文件"
                    }
                } catch {
                    Write-LabLog "安装 JetBrains Mono 失败: $($_.Exception.Message)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 6. 7-Zip (64位)
            # ------------------------------------------------------------------
            "7zip" {
                if (-not $DownloadOnly -and ((Test-Path "C:\Program Files\7-Zip\7z.exe") -or (Get-Command "7z" -ErrorAction SilentlyContinue))) {
                    Add-ToSystemPath "C:\Program Files\7-Zip"
                    Write-LabLog "检测到 7-Zip 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "7z-x64.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 1048576 -RefreshCache:$forceRefresh) { @() } elseif ($resolvedUrlCache.ContainsKey("7zip")) { $resolvedUrlCache["7zip"] } else { Resolve-7ZipUrls }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 1048576 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }
                # 7-Zip 无签名：无钉死哈希时拒绝执行（fail-closed，不误杀已填哈希的正常路径）。
                if (-not (Get-LabComponentSha256 -Config $Config -Id "7zip")) {
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "7-Zip 官方包无签名且未配置 componentSha256.7zip，拒绝执行；请填入钉死版本官方 SHA256")
                    break
                }
                Write-LabLog "正在静默安装 7-Zip..." "INFO"
                $p = Start-Process -FilePath $pkg -ArgumentList "/S" -Wait -PassThru
                if ($p.ExitCode -eq 0 -or (Test-Path "C:\Program Files\7-Zip\7z.exe")) {
                    Add-ToSystemPath "C:\Program Files\7-Zip"
                    Write-LabLog "7-Zip 安装成功并已加入系统 PATH！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "7-Zip 安装失败 (ExitCode=$($p.ExitCode))" "ERROR"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 7. Git for Windows
            # ------------------------------------------------------------------
            "git" {
                if (-not $DownloadOnly -and ((Test-Path "C:\Program Files\Git\cmd\git.exe") -or (Get-Command "git" -ErrorAction SilentlyContinue))) {
                    Add-ToSystemPath "C:\Program Files\Git\cmd"
                    Initialize-GitDeveloperConfig
                    Write-LabLog "检测到 Git 已安装，已确保极客配置生效并跳过重装" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "Git-64-bit.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 30000000 -RefreshCache:$forceRefresh) { @() } elseif ($resolvedUrlCache.ContainsKey("git")) { $resolvedUrlCache["git"] } else { Resolve-GitUrls -MirrorContext $MirrorContext }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 30000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 Git for Windows (约需 15~25 秒)..." "INFO"
                $gitArgs = '/VERYSILENT /NORESTART /NOCANCEL /SP- /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS /o:PathOption=Cmd /COMPONENTS="icons,ext\reg\shellhere,assoc,assoc_sh"'
                $p = Start-Process -FilePath $pkg -ArgumentList $gitArgs -Wait -PassThru
                if ($p.ExitCode -eq 0 -or (Test-Path "C:\Program Files\Git\cmd\git.exe")) {
                    Add-ToSystemPath "C:\Program Files\Git\cmd"
                    Update-SessionPath
                    Initialize-GitDeveloperConfig
                    Write-LabLog "Git for Windows 安装并优化配置完成！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "Git 安装失败 (ExitCode=$($p.ExitCode))" "ERROR"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 8. Everything (64位)
            # ------------------------------------------------------------------
            "everything" {
                if (-not $DownloadOnly -and (Test-Path "C:\Program Files\Everything\Everything.exe")) {
                    Write-LabLog "检测到 Everything 已安装，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "Everything-x64-Setup.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 1048576 -RefreshCache:$forceRefresh) { @() } elseif ($resolvedUrlCache.ContainsKey("everything")) { $resolvedUrlCache["everything"] } else { Resolve-EverythingUrls }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 1048576 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 Everything 并启用后台极速索引服务..." "INFO"
                $evArgs = "/S -install-service -install-desktop-shortcut -install-run-on-system-startup"
                $p = Start-Process -FilePath $pkg -ArgumentList $evArgs -Wait -PassThru
                if ($p.ExitCode -eq 0 -or (Test-Path "C:\Program Files\Everything\Everything.exe")) {
                    try {
                        Start-Process -FilePath "C:\Program Files\Everything\Everything.exe" -ArgumentList "-startup" -ErrorAction SilentlyContinue
                    } catch {}
                    Write-LabLog "Everything 安装完成并已启动全盘实时秒搜索引！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                } else {
                    Write-LabLog "Everything 安装失败 (ExitCode=$($p.ExitCode))" "ERROR"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 9. Snipaste (绿色免安装版)
            # ------------------------------------------------------------------
            "snipaste" {
                $snipDir = Join-Path $toolsDir "Snipaste"
                $snipExe = Join-Path $snipDir "Snipaste.exe"
                if (-not $DownloadOnly -and (Test-Path $snipExe)) {
                    Write-LabLog "检测到 Snipaste 已就绪 ($snipExe)，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "Snipaste-x64.zip"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 8000000 -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id "snipaste")) { @() } elseif ($resolvedUrlCache.ContainsKey("snipaste")) { $resolvedUrlCache["snipaste"] } else { Resolve-SnipasteUrls }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 8000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在部署 Snipaste 到 $snipDir ..." "INFO"
                try {
                    $tmpSnip = Join-Path $CacheDir "_tmp_snipaste"
                    if (Test-Path $tmpSnip) { Remove-Item $tmpSnip -Recurse -Force -ErrorAction SilentlyContinue }
                    Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpSnip
                    $foundSnip = Get-ChildItem -Path $tmpSnip -Recurse -Filter "Snipaste.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
                    if (-not $foundSnip) { throw "解压后未找到 Snipaste.exe" }
                    $snipTrust = Test-LabZipComponentTrust -Config $Config -Id "snipaste" -ArchivePath $pkg -InnerExePath $foundSnip.FullName
                    if (-not $snipTrust.Trusted) {
                        Write-LabLog "Snipaste 拒绝部署/启动：$($snipTrust.Reason)" "WARN"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason $snipTrust.Reason)
                        Remove-Item $tmpSnip -Recurse -Force -ErrorAction SilentlyContinue
                        break
                    }
                    if (-not (Test-Path $snipDir)) { New-Item -ItemType Directory -Path $snipDir -Force | Out-Null }
                    Copy-Item -Path (Join-Path $foundSnip.DirectoryName "*") -Destination $snipDir -Recurse -Force
                    Remove-Item $tmpSnip -Recurse -Force -ErrorAction SilentlyContinue
                    if (Test-Path $snipExe) {
                        New-DesktopShortcut -Name "Snipaste 截图" -TargetPath $snipExe -Description "F1截图 / F3贴图"
                        Start-Process -FilePath $snipExe -ErrorAction SilentlyContinue
                        Write-LabLog "Snipaste 部署完成并已后台启动（按 F1 截图 / F3 贴图）！" "OK"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                    } else {
                        throw "解压后未找到 Snipaste.exe"
                    }
                } catch {
                    Write-LabLog "Snipaste 部署失败: $($_.Exception.Message)" "ERROR"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 10. TrafficMonitor 任务栏实时网速/CPU/内存监控
            # ------------------------------------------------------------------
            "trafficmonitor" {
                $tmDir = Join-Path $toolsDir "TrafficMonitor"
                $tmExe = Join-Path $tmDir "TrafficMonitor.exe"
                if (-not $DownloadOnly -and (Test-Path $tmExe)) {
                    Write-LabLog "检测到 TrafficMonitor 已就绪，跳过" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    break
                }
                $pkg = Join-Path $CacheDir "TrafficMonitor-x64.zip"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 1000000 -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id "trafficmonitor")) { @() } elseif ($resolvedUrlCache.ContainsKey("trafficmonitor")) { $resolvedUrlCache["trafficmonitor"] } else { Resolve-TrafficMonitorUrls -MirrorContext $MirrorContext }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 1000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在部署 TrafficMonitor 实时性能与网速悬浮监控..." "INFO"
                try {
                    $tmpTm = Join-Path $CacheDir "_tmp_tm"
                    if (Test-Path $tmpTm) { Remove-Item $tmpTm -Recurse -Force -ErrorAction SilentlyContinue }
                    Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpTm
                    $foundTm = Get-ChildItem -Path $tmpTm -Recurse -Filter "TrafficMonitor.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
                    $tmTrust = if ($foundTm) { Test-LabZipComponentTrust -Config $Config -Id "trafficmonitor" -ArchivePath $pkg -InnerExePath $foundTm.FullName } else { $null }
                    if ($foundTm -and -not $tmTrust.Trusted) {
                        Write-LabLog "TrafficMonitor 拒绝部署/启动：$($tmTrust.Reason)" "WARN"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Partial" -Reason $tmTrust.Reason)
                    } elseif ($foundTm) {
                        if (-not (Test-Path $tmDir)) { New-Item -ItemType Directory -Path $tmDir -Force | Out-Null }
                        Copy-Item -Path (Join-Path $foundTm.DirectoryName "*") -Destination $tmDir -Recurse -Force
                        New-DesktopShortcut -Name "TrafficMonitor 网速监控" -TargetPath $tmExe -Description "任务栏实时网速/CPU/内存监控"
                        Start-Process -FilePath $tmExe -WorkingDirectory $tmDir -ErrorAction SilentlyContinue
                        Write-LabLog "TrafficMonitor 已启动，实时网速与 CPU/内存监控已就位！" "OK"
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                    } else {
                        throw "解压后未找到 TrafficMonitor.exe"
                    }
                    Remove-Item $tmpTm -Recurse -Force -ErrorAction SilentlyContinue
                } catch {
                    Write-LabLog "TrafficMonitor 部署失败: $($_.Exception.Message)" "WARN"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            # ------------------------------------------------------------------
            # 11. Visual Studio Code + 11款精选插件 + 扩展缓存秒恢复
            # ------------------------------------------------------------------
            "vscode" {
                $existingCode = Find-VsCodeCmd
                if (-not $DownloadOnly -and $existingCode) {
                    Write-LabLog "检测到 VS Code 已安装，跳过主程序安装，直接同步满配配置与插件..." "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "已检测到安装，跳过重装")
                    Initialize-VsCodeConfigAndExtensions -Config $Config -CacheDir $CacheDir
                    break
                }
                $pkg = Join-Path $CacheDir "VSCodeUserSetup-x64.exe"
                Wait-LabPrefetchFile -OutFile $pkg -PrefetchCtx $prefetchCtx -MaxWaitSec $timeoutSec
                $urls = if (Test-LabCacheReady -FilePath $pkg -MinSizeBytes 60000000 -RefreshCache:$forceRefresh) { @() } elseif ($resolvedUrlCache.ContainsKey("vscode")) { $resolvedUrlCache["vscode"] } else { Resolve-VsCodeUrls -MirrorContext $MirrorContext }
                $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName $item.name -MinSizeBytes 60000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -RequireValidSignature:($requireSignature -and $item.id -in @("vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","git","everything","vscode")) -RefreshCache:$forceRefresh -ExpectedSha256 (Get-LabComponentSha256 -Config $Config -Id $item.id) -ExpectedPublisherPatterns @(Get-LabExpectedPublishers -Id $item.id)
                if (-not $ok) { [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason ("下载失败：" + $script:LabStats.LastDownloadErrors[$item.name])); break }
                if ($DownloadOnly) { continue }

                Write-LabLog "正在静默安装 VS Code（含右键菜单与 PATH 配置）..." "INFO"
                $vscArgs = '/VERYSILENT /NORESTART /MERGETASKS=!runcode,addcontextmenufiles,addcontextmenufolders,associatewithfiles,addtopath'
                $p = Start-Process -FilePath $pkg -ArgumentList $vscArgs -Wait -PassThru
                Update-SessionPath
                if ($p.ExitCode -eq 0 -or (Find-VsCodeCmd)) {
                    Write-LabLog "VS Code 安装成功！" "OK"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装器或部署流程返回成功，等待安装后复查")
                    Initialize-VsCodeConfigAndExtensions -Config $Config -CacheDir $CacheDir
                } else {
                    Write-LabLog "VS Code 安装失败 (ExitCode=$($p.ExitCode))" "ERROR"
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装或部署失败，详见日志中的退出码/异常")
                }
            }

            default {
                Write-LabLog "未知组件 ID: $($item.id)，已跳过" "WARN"
                [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "未知组件 ID：$($item.id)")
            }
        }
        } catch {
            [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "组件处理异常，后续组件继续执行：$($_.Exception.Message)")
        }

        # 安装后统一复查：只有目标真实存在才保留成功；DownloadOnly 只验证缓存包。
        try {
            if ($DownloadOnly) {
                $desc = $null
                if ($item.id -eq "aria2") {
                    $desc = [PSCustomObject]@{ OutFile = (Join-Path $CacheDir "aria2-win64.zip"); MinSizeBytes = [int64]1500000; RequireValidSignature = $false; ExpectedSha256 = (Get-LabComponentSha256 -Config $Config -Id "aria2"); ExpectedPublisherPatterns = @() }
                } else {
                    $desc = Get-SoftwareComponentDescriptor -Id $item.id -CacheDir $CacheDir -ToolsDir $toolsDir -MirrorContext $MirrorContext -Config $Config
                }
                if ($desc) {
                    $verify = Get-LabFileVerification -FilePath $desc.OutFile -MinSizeBytes $desc.MinSizeBytes -RequireValidSignature:($requireSignature -and [bool]$desc.RequireValidSignature) -ExpectedSha256 ([string]$desc.ExpectedSha256) -ExpectedPublisherPatterns @($desc.ExpectedPublisherPatterns)
                    if ($verify.Valid) {
                        [void](Add-LabItemResult -Category "离线缓存" -Name $item.name -Status "Success" -Reason "离线包已下载并通过校验：$($desc.OutFile)")
                    } else {
                        $existing = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "软件安装" -and $_.Name -eq $item.name }) | Select-Object -Last 1
                        if (-not $existing -or $existing.Status -ne "Failed") {
                            [void](Add-LabItemResult -Category "离线缓存" -Name $item.name -Status "Failed" -Reason $verify.Reason)
                        }
                    }
                }
            } elseif ($item.id -eq "aria2") {
                $ariaExeCheck = Join-Path $toolsDir "aria2\aria2c.exe"
                if (Test-Path $ariaExeCheck) {
                    $existing = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "软件安装" -and $_.Name -eq $item.name }) | Select-Object -Last 1
                    if ($existing -and $existing.Status -eq "Success") {
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装后复查 aria2c.exe 存在")
                    }
                }
            } else {
                $desc = Get-SoftwareComponentDescriptor -Id $item.id -CacheDir $CacheDir -ToolsDir $toolsDir -MirrorContext $MirrorContext -Config $Config
                $existing = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "软件安装" -and $_.Name -eq $item.name }) | Select-Object -Last 1
                if ($desc -and $desc.AlreadyInstalled) {
                    if ($existing -and $existing.Status -eq "Success") {
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Success" -Reason "安装后复查目标已存在")
                    } elseif (-not $existing) {
                        [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Skipped" -Reason "复查目标已存在")
                    }
                } elseif ($existing -and $existing.Status -eq "Success") {
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "安装器返回成功，但安装后复查未检测到目标，可能需要重启、权限不足或安装包损坏")
                } elseif (-not $existing) {
                    [void](Add-LabItemResult -Category "软件安装" -Name $item.name -Status "Failed" -Reason "组件未产生成功/跳过结果，复查也未检测到目标")
                }
            }
        } catch {
            Write-LabLog "组件安装后复查异常 [$($item.name)]：$($_.Exception.Message)" "WARN"
        }
    }
    } finally {
        Stop-LabPrefetchPipeline -PrefetchCtx $prefetchCtx
    }

    if ($DownloadOnly) {
        $cacheResults = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "离线缓存" })
        $cacheOk = @($cacheResults | Where-Object { $_.Status -eq "Success" }).Count
        if ($cacheOk -eq $enabledSoft.Count) {
            Write-LabLog "全部离线缓存包已准备就绪并通过校验。" "OK"
        } else {
            Write-LabLog "离线缓存未全部就绪：$cacheOk / $($enabledSoft.Count) 个通过校验，失败原因见逐项报告。" "WARN"
        }
    } else {
        # 顺手彩蛋：如果机房原本就预装了 Python(pip) 或 Node.js(npm)，自动切国内高速镜像源！
        if ($MirrorContext -and $MirrorContext.UseDomesticMirror) {
            Update-SessionPath
            try {
                if (Get-Command "pip" -ErrorAction SilentlyContinue) {
                    & pip config set global.index-url https://pypi.tuna.tsinghua.edu.cn/simple 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        Write-LabLog "检测到机房已装 Python，已将 pip 切换为清华镜像源" "OK"
                        [void](Add-LabItemResult -Category "软件配置" -Name "pip 镜像源" -Status "Success" -Reason "已切换为清华源")
                    } else {
                        [void](Add-LabItemResult -Category "软件配置" -Name "pip 镜像源" -Status "Failed" -Reason "pip config 退出码 $LASTEXITCODE")
                    }
                }
            } catch {}
            try {
                if (Get-Command "npm" -ErrorAction SilentlyContinue) {
                    & npm config set registry https://registry.npmmirror.com 2>$null | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        Write-LabLog "检测到机房已装 Node.js，已将 npm 切换为 npmmirror" "OK"
                        [void](Add-LabItemResult -Category "软件配置" -Name "npm 镜像源" -Status "Success" -Reason "已切换为 npmmirror")
                    } else {
                        [void](Add-LabItemResult -Category "软件配置" -Name "npm 镜像源" -Status "Failed" -Reason "npm config 退出码 $LASTEXITCODE")
                    }
                }
            } catch {}
        }
    }
}

# 所有可执行动作由本地目录生成，客户端不可指定 URL、命令或安装参数。
function Get-LabStoreApps {
    @(
        @{ id="pcl"; name="PCL2"; group="游戏"; note="龙腾猫跃的 Minecraft 启动器，独立下载" }
        @{ id="osu"; name="osu!"; group="游戏"; note="跟着节拍点按音符"; package="ppy.osu" }
        @{ id="kart"; name="SuperTuxKart"; group="游戏"; note="卡丁车竞速与道具赛"; package="SuperTuxKart.SuperTuxKart" }
        @{ id="luanti"; name="Luanti"; group="游戏"; note="自由搭建方块世界"; package="LuantiTeam.Luanti" }
        @{ id="ttd"; name="OpenTTD"; group="游戏"; note="规划铁路与运输网络"; package="OpenTTD.OpenTTD" }
        @{ id="tux"; name="SuperTux"; group="游戏"; note="企鹅横版跳跃冒险"; package="SuperTux.SuperTux" }
        @{ id="steam"; name="Steam"; group="游戏"; note="管理自己的游戏库"; package="Valve.Steam" }
        @{ id="stars"; name="Stellarium"; group="探索"; note="从地球上任意地点看星空"; package="Stellarium.Stellarium" }
        @{ id="math"; name="GeoGebra"; group="探索"; note="拖动函数图像和几何模型"; package="GeoGebra.CalculatorSuite" }
        @{ id="wall"; name="Lively Wallpaper"; group="探索"; note="互动动态壁纸，会占用图形资源"; package="rocksdanister.LivelyWallpaper" }
        @{ id="godot"; name="Godot"; group="创作"; note="自己做 2D 和 3D 游戏"; package="GodotEngine.GodotEngine" }
        @{ id="krita"; name="Krita"; group="创作"; note="画插画与逐帧动画"; package="KDE.Krita" }
        @{ id="blender"; name="Blender"; group="创作"; note="建模、渲染与动画"; package="BlenderFoundation.Blender" }
        @{ id="obs"; name="OBS Studio"; group="创作"; note="录屏与直播"; package="OBSProject.OBSStudio" }
        @{ id="cut"; name="Kdenlive"; group="创作"; note="多轨视频剪辑"; package="KDE.Kdenlive" }
        @{ id="audio"; name="Audacity"; group="创作"; note="剪音乐、录音与降噪"; package="Audacity.Audacity" }
        @{ id="score"; name="MuseScore"; group="创作"; note="写谱与试听合奏"; package="Musescore.Musescore" }
        @{ id="bili"; name="哔哩哔哩"; group="影音"; note="看视频与番剧"; package="Bilibili.Bilibili" }
        @{ id="music"; name="网易云音乐"; group="影音"; note="听歌与同步歌单"; package="NetEase.CloudMusic" }
        @{ id="vlc"; name="VLC"; group="影音"; note="播放本地视频与音频"; package="VideoLAN.VLC" }
        @{ id="send"; name="LocalSend"; group="工具"; note="手机、平板和电脑互传"; package="LocalSend.LocalSend" }
        @{ id="search"; name="Everything"; group="工具"; note="按文件名快速搜索"; package="voidtools.Everything" }
        @{ id="zip"; name="7-Zip"; group="工具"; note="解压和打包文件"; package="7zip.7zip" }
        @{ id="power"; name="PowerToys"; group="工具"; note="取色、分区与快捷工具"; package="Microsoft.PowerToys" }
        @{ id="pdf"; name="SumatraPDF"; group="工具"; note="轻量阅读 PDF 和电子书"; package="SumatraPDF.SumatraPDF" }
        @{ id="code"; name="VS Code"; group="开发"; note="写代码、调试与终端"; package="Microsoft.VisualStudioCode" }
        @{ id="git"; name="Git"; group="开发"; note="管理项目版本"; package="Git.Git" }
        @{ id="java"; name="Temurin JDK 21"; group="开发"; note="Java 开发和部分游戏版本"; package="EclipseAdoptium.Temurin.21.JDK" }
    )
}

function Get-LabWinGetPath {
    if (-not $env:LOCALAPPDATA) { return "" }
    $alias = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\winget.exe"
    if (Test-Path -LiteralPath $alias -PathType Leaf) { return $alias }
    return ""
}

function Install-LabPcl {
    param([string]$CacheDir)
    $root = Join-Path $env:LOCALAPPDATA "LabBoost\Apps\PCL2\2.99.1.1"
    $exe = Join-Path $root "Plain Craft Launcher 2.exe"
    $exeHash = "dc4590213f4f63d9a02b7de64b1919b66c04bf4a402398fb5e005f3897c1cc5c"
    if (Test-Path -LiteralPath $exe) {
        if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $exeHash) {
            throw "PCL2 程序已更新或发生变化。已保留原文件，请手动检查 $exe"
        }
        Write-LabLog "已核验本地 PCL2，跳过联网与解压" "OK"
        return $exe
    }
    $revision = "827f9a387edb6b54df53ed1edc0c1e07504c7b93"
    $file = [uri]::EscapeDataString("最新正式版.zip")
    $urls = @("https://raw.githubusercontent.com/Meloong-Git/PCL/$revision/$file",
              "https://github.com/Meloong-Git/PCL/raw/$revision/$file")
    $archive = Join-Path $CacheDir "PCL2-2.99.1.1.zip"
    $hash = "623c792932081849186e5cb36473127f9c5c29ed292d99d6f3ea8e23a4cc7d4d"
    if (-not (Invoke-LabDownload -Urls $urls -OutFile $archive -DisplayName "PCL2 正式版" -MinSizeBytes 2600000 -ExpectedSha256 $hash)) {
        throw "PCL2 下载或校验失败，请检查 GitHub 连接或提供对应原版缓存"
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    [void][IO.Directory]::CreateDirectory($root)
    $tmp = Join-Path $root ([guid]::NewGuid().ToString("N") + ".tmp")
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($archive)
        try {
            $entry = $zip.GetEntry("Plain Craft Launcher 2.exe")
            if (-not $entry -or $entry.Length -ne 6028288) { throw "PCL2 包结构不匹配" }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $tmp, $false)
        } finally { $zip.Dispose() }
        if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ne $exeHash) { throw "PCL2 主程序校验失败" }
        [IO.File]::Move($tmp,$exe)
    } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } }
    Write-LabLog "已安装 PCL2 到 $root" "OK"
    return $exe
}

function Start-LabPcl {
    param([string]$Exe)
    $folder = Split-Path -Parent $Exe
    if (Test-IsAdministrator) {
        # 由当前桌面 Explorer 发起，避免直接继承队列的管理员权限。
        $shell = New-Object -ComObject Shell.Application -ErrorAction Stop
        $handle = 0
        $desktop = $null
        try { $desktop = $shell.Windows().FindWindowSW(0, $null, 8, [ref]$handle, 1) } catch {}
        if ($desktop -and $desktop.Document.Application) {
            $desktop.Document.Application.ShellExecute($Exe, "", $folder, "open", 1)
        } else {
            Start-Process -FilePath (Join-Path $env:SystemRoot "explorer.exe") -ArgumentList ('"' + $Exe + '"') -ErrorAction Stop
        }
    } else {
        Start-Process -FilePath $Exe -WorkingDirectory $folder -ErrorAction Stop
    }
    Write-LabLog "已向 Windows 请求打开 PCL2，游戏版本及登录在启动器内选择" "OK"
}

function Invoke-LabAppInstall {
    param([string]$Id, [string]$CacheDir, [switch]$Launch)
    $app = Get-LabStoreApps | Where-Object { $_.id -eq $Id } | Select-Object -First 1
    if (-not $app) { throw "无效应用编号" }
    if ($app.id -eq "pcl") {
        $path = Install-LabPcl -CacheDir $CacheDir
        if ($Launch) { Start-LabPcl -Exe $path }
        return
    }
    $winget = Get-LabWinGetPath
    if (-not $winget) { throw "请从 Microsoft Store 安装或更新应用安装程序，启用 WinGet" }
    # 在子进程中核验 Windows 应用包，避免以管理员身份信任用户可写目录中的同名程序。
    $installer = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction Stop |
        Where-Object { $_.PackageFamilyName -eq "Microsoft.DesktopAppInstaller_8wekyb3d8bbwe" -and $_.Status -eq "Ok" } |
        Select-Object -First 1
    if (-not $installer -or -not $installer.InstallLocation) { throw "未能验证微软应用安装程序" }
    $winget = Join-Path $installer.InstallLocation "winget.exe"
    if (-not (Test-Path -LiteralPath $winget -PathType Leaf)) { throw "请更新微软应用安装程序" }
    Write-LabLog "正在通过 WinGet 安装 $($app.name) [$($app.package)]" "STEP"
    & $winget install --id $app.package --exact --source winget --silent --disable-interactivity --no-upgrade --accept-source-agreements --accept-package-agreements
    $code = $LASTEXITCODE
    if ($code -eq 0) { Write-LabLog "WinGet 已完成 $($app.name)" "OK"; return }
    if ($code -in @(0x8A150061,0x8A15010D)) { Write-LabLog "$($app.name) 已安装，无需升级" "INFO"; return }
    throw "WinGet 未完成 $($app.name)，退出码 $code，详见任务日志"
}
