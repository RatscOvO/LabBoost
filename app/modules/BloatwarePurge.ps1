# ==============================================================================
# LabBoost BloatwarePurge Module v4.3 - 流氓清理与残留复查
# 十维猎杀 + 野生巢穴扫荡 + NtSuspendProcess双进程冻结斩首 + COM右键深度清除
# 全方位浏览器反劫持(快捷方式+组策略) + 保留软件温和去弹窗 + IFEO内核免疫护盾
# ==============================================================================

# H5: 只匹配已知流氓导航域名本身，不再用 nav./dh./uz. 等通用子串，
# 避免把学校 nav.xxx.edu.cn 等正常主页策略误判为劫持。
$script:BrowserHijackDomainPattern = '(?i)(^|[^A-Za-z0-9.-])(www\.)?(2345\.(com|cn)|hao123\.com|duba\.com|so\.com|360\.cn|tt98\.com|114la\.com|2345\.net)([^A-Za-z0-9.-]|$)'
$script:BrowserHijackUrlPattern = '(?i)(https?://[^\s"'']*(2345\.(com|cn)|hao123\.com|duba\.com|so\.com|360\.cn|tt98\.com|114la\.com)|--homepage[=\s]|--new-tab-page[=\s])'

function Initialize-LabProcNative {
    if (-not ("LabProcNative" -as [type])) {
        try {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class LabProcNative {
    [DllImport("ntdll.dll")]
    public static extern int NtSuspendProcess(IntPtr processHandle);
}
"@ -ErrorAction SilentlyContinue
        } catch {}
    }
}

function Get-DirectorySizeBytes {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
        return [int64]0
    }
    try {
        $sum = (Get-LabItemsUnderRoot -Root $Path -FilesOnly | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return [int64]0 }
        return [int64]$sum
    } catch {
        return [int64]0
    }
}

function Format-InstallDateDisplay {
    param([string]$RawDate)
    if ([string]::IsNullOrWhiteSpace($RawDate)) { return "-" }
    $d = $RawDate.Trim()
    if ($d -match '^(\d{4})(\d{2})(\d{2})$') {
        return "$($Matches[1])-$($Matches[2])-$($Matches[3])"
    }
    if ($d.Length -gt 10) { return $d.Substring(0, 10) }
    return $d
}

function Format-SizeDisplay {
    param($EstimatedSizeKB, [int64]$Bytes = 0)
    $mb = 0.0
    if ($Bytes -gt 0) {
        $mb = [math]::Round($Bytes / 1MB, 1)
    } elseif ($null -ne $EstimatedSizeKB) {
        try {
            $kb = [double]$EstimatedSizeKB
            if ($kb -gt 0) { $mb = [math]::Round($kb / 1024.0, 1) }
        } catch {}
    }
    if ($mb -le 0) { return "-" }
    if ($mb -ge 1024) {
        return ("{0:N1} GB" -f ($mb / 1024.0))
    }
    return ("{0:N1} MB" -f $mb)
}

function Test-IsProtectedSoftwareName {
    param(
        [string]$Text,
        $Rules
    )
    if ([string]::IsNullOrWhiteSpace($Text) -or -not $Rules -or -not $Rules.protectedPatterns) {
        return $false
    }
    foreach ($pat in $Rules.protectedPatterns) {
        if ($Text -match $pat) { return $true }
    }
    return $false
}

function Get-SoftwareRiskAssessment {
    param(
        [string]$Name,
        [string]$Publisher = "",
        $Rules,
        [string]$InstallLocation = ""
    )
    if ([string]::IsNullOrWhiteSpace($Name) -or -not $Rules) {
        return [PSCustomObject]@{ Level = "SAFE"; Reason = "" }
    }
    $pub = if ($Publisher) { $Publisher.Trim() } else { "" }
    $loc = if ($InstallLocation) { $InstallLocation.Trim() } else { "" }
    $jointText = "$Name $pub $loc"

    # 1) 强保护：教学/认证/VM/Office 等，即使名称含类别词或厂商命中流氓名单也不自动删。
    if ($Rules.strongProtectedPatterns) {
        foreach ($pat in $Rules.strongProtectedPatterns) {
            if ($jointText -match $pat) {
                return [PSCustomObject]@{ Level = "PROTECTED"; Reason = "教学/认证/虚拟机强保护名单" }
            }
        }
    }
    $publisherIsRogue = $false
    if ($pub -and $Rules.roguePublisherPatterns) {
        foreach ($rpub in $Rules.roguePublisherPatterns) {
            if ($pub -match $rpub) { $publisherIsRogue = $true; break }
        }
    }
    # 2) 白名单优先于类别：名称命中白名单且发布者不是已知流氓厂商时受保护。
    #    但 Intel/Microsoft/Adobe 等宽泛前缀必须有发布者或安装路径佐证，
    #    防止“Microsoft壁纸”之类换皮借白名单隐藏；Publisher 单独伪造 Microsoft 也不再无条件保护。
    $nameProtected = Test-IsProtectedSoftwareName -Text $Name -Rules $Rules
    if ($nameProtected -and -not $publisherIsRogue) {
        $genericVendor = $null
        if ($Name -match '^(?i)Microsoft\b') { $genericVendor = 'Microsoft' }
        elseif ($Name -match '^(?i)Windows\b') { $genericVendor = 'Microsoft|Windows' }
        elseif ($Name -match '^(?i)Intel\b') { $genericVendor = 'Intel' }
        elseif ($Name -match '^(?i)(AMD|NVIDIA|Realtek)\b') { $genericVendor = $Matches[1] }
        elseif ($Name -match '^(?i)Adobe\b') { $genericVendor = 'Adobe' }
        if (-not $genericVendor -or $pub -match $genericVendor -or $loc -match $genericVendor) {
            return [PSCustomObject]@{ Level = "PROTECTED"; Reason = "教学/系统/开发软件白名单保护（名称+发布者+路径联合判定）" }
        }
    }
    if ($pub -match '(?i)^Microsoft(\s+Corporation)?$' -and
        ($loc -match '(?i)\\(Microsoft|Windows)(\\|$)' -or $Name -match '(?i)^(Microsoft|Windows)\b')) {
        return [PSCustomObject]@{ Level = "PROTECTED"; Reason = "微软官方组件保护（发布者+名称/路径联合判定）" }
    }
    # 3) 已知流氓类别全名/特征。
    if ($Rules.categories) {
        foreach ($cat in $Rules.categories) {
            foreach ($pat in $cat.patterns) {
                if ($Name -match $pat) {
                    return [PSCustomObject]@{ Level = "HIGH"; Reason = $cat.category }
                }
            }
        }
    }
    # 4) 已知流氓厂商（强保护已在第 1 步排除）。
    if ($publisherIsRogue) {
        return [PSCustomObject]@{ Level = "HIGH"; Reason = "已知流氓厂商 ($pub)" }
    }
    # 5) 路径/发布者命中白名单也保护（名称未命中时）。
    if (-not $publisherIsRogue -and (Test-IsProtectedSoftwareName -Text "$pub $loc" -Rules $Rules)) {
        return [PSCustomObject]@{ Level = "PROTECTED"; Reason = "发布者/安装路径命中白名单" }
    }
    if ($Rules.heuristicNamePatterns) {
        foreach ($hpat in $Rules.heuristicNamePatterns) {
            if ($Name -match $hpat) {
                return [PSCustomObject]@{ Level = "MEDIUM"; Reason = "疑似换皮流氓/收费工具" }
            }
        }
    }
    return [PSCustomObject]@{ Level = "OTHER"; Reason = "普通第三方软件" }
}

function Match-BloatwareCategory {
    param(
        [string]$Text,
        $Rules,
        [string]$Publisher = "",
        [string]$InstallLocation = ""
    )
    $res = Get-SoftwareRiskAssessment -Name $Text -Publisher $Publisher -Rules $Rules -InstallLocation $InstallLocation
    if ($res.Level -in @("HIGH", "MEDIUM")) { return $res.Reason }
    return $null
}

function Get-RogueWildFolders {
    param($Config)
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    if (-not $Config -or -not $Config.bloatwareRules -or -not $Config.bloatwareRules.rogueFolderPatterns) {
        return ,$results
    }
    $rules = $Config.bloatwareRules
    $scanRoots = @(
        $env:APPDATA,
        $env:LOCALAPPDATA,
        (Join-Path $env:LOCALAPPDATA "Programs"),
        $env:ProgramData,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)}
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path $_ -PathType Container) } | Sort-Object -Unique
    $seenPaths = @{}
    $queue = [System.Collections.Generic.Queue[PSCustomObject]]::new()
    foreach ($root in $scanRoots) {
        $queue.Enqueue([PSCustomObject]@{ Path = $root; Depth = 0; Root = $root })
    }
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $dirs = @()
        try {
            $dirs = @(Get-ChildItem -LiteralPath $current.Path -Directory -Force -ErrorAction Stop)
        } catch {
            Write-LabLog "野生目录扫描无法读取 $($current.Path)：$($_.Exception.Message)" "DEBUG"
            continue
        }
        foreach ($dir in $dirs) {
            $full = $dir.FullName
            $relative = $full.Substring($current.Root.Length).TrimStart('\')
            $isKingsoft = ($dir.Name -ieq "Kingsoft")
            if (-not $isKingsoft -and (Test-IsProtectedSoftwareName -Text $dir.Name -Rules $rules)) {
                continue
            }
            $matchedPat = $null
            if (-not $isKingsoft) {
                foreach ($pat in $rules.rogueFolderPatterns) {
                    if ($dir.Name -match $pat -or $relative -match $pat) {
                        $matchedPat = $pat
                        break
                    }
                }
            }
            if ($matchedPat) {
                $key = $full.ToLowerInvariant()
                if (-not $seenPaths.ContainsKey($key)) {
                    $seenPaths[$key] = $true
                    $bytes = Get-DirectorySizeBytes -Path $full
                    $results.Add([PSCustomObject]@{
                        Name = $relative
                        FullPath = $full
                        SizeMB = [math]::Round($bytes / 1MB, 2)
                        SizeBytes = $bytes
                        Pattern = $matchedPat
                    })
                }
                continue
            }
            if ($current.Depth -lt 1) {
                # 只深入一层厂商目录，避免全盘递归拖慢机房机器。
                if ($dir.Name -notmatch '^(Microsoft|Windows|Packages|Temp|Cache|Google|Mozilla|JetBrains|VMware|VirtualBox)$') {
                    $queue.Enqueue([PSCustomObject]@{ Path = $full; Depth = $current.Depth + 1; Root = $current.Root })
                }
            }
        }
    }
    return ,$results
}

function Get-ComContextMenuRogueEntries {
    param($Config)

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    if (-not $Config -or -not $Config.bloatwareRules) { return ,$results }
    $rules = $Config.bloatwareRules

    $comRoots = @(
        "HKLM:\SOFTWARE\Classes\*\shellex\ContextMenuHandlers",
        "HKLM:\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers",
        "HKLM:\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers",
        "HKLM:\SOFTWARE\Classes\Folder\shellex\ContextMenuHandlers",
        "HKCU:\Software\Classes\*\shellex\ContextMenuHandlers",
        "HKCU:\Software\Classes\Directory\shellex\ContextMenuHandlers",
        "HKCU:\Software\Classes\Directory\Background\shellex\ContextMenuHandlers",
        "HKCU:\Software\Classes\Folder\shellex\ContextMenuHandlers"
    )

    foreach ($cr in $comRoots) {
        if (-not (Test-Path -LiteralPath $cr)) { continue }
        Get-ChildItem -LiteralPath $cr -ErrorAction SilentlyContinue | ForEach-Object {
            $subName = $_.PSChildName
            $subPath = $_.PSPath
            $guidVal = ""
            try {
                $pObj = Get-ItemProperty -LiteralPath $subPath -ErrorAction SilentlyContinue
                if ($pObj -and $pObj.'(default)') { $guidVal = [string]$pObj.'(default)' }
            } catch {}

            $dllPath = ""
            if ($guidVal -match '\{[0-9A-Fa-f\-]{36}\}') {
                $clsid = $Matches[0]
                foreach ($clsidRoot in @("HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32", "HKCU:\Software\Classes\CLSID\$clsid\InprocServer32")) {
                    if (Test-Path -LiteralPath $clsidRoot) {
                        try {
                            $dObj = Get-ItemProperty -LiteralPath $clsidRoot -ErrorAction SilentlyContinue
                            if ($dObj -and $dObj.'(default)') {
                                $dllPath = [string]$dObj.'(default)'
                                break
                            }
                        } catch {}
                    }
                }
            }

            $checkStr = "$subName $dllPath"
            if (Test-IsProtectedSoftwareName -Text $checkStr -Rules $rules) { return }

            $hitCat = Match-BloatwareCategory -Text $checkStr -Rules $rules
            if (-not $hitCat -and $rules.processPatterns) {
                foreach ($pp in $rules.processPatterns) {
                    if ($checkStr -match $pp) { $hitCat = "流氓 COM 右键注入"; break }
                }
            }
            if ($hitCat) {
                $results.Add([PSCustomObject]@{
                    Name     = $subName
                    RegPath  = $subPath
                    DllPath  = $dllPath
                    Category = $hitCat
                })
            }
        }
    }

    return ,$results
}

function Get-BrowserPolicyHijacks {
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $urlPat = $script:BrowserHijackDomainPattern

    $policyRoots = @(
        @{ Browser = "Edge (HKLM)";   Path = "HKLM:\SOFTWARE\Policies\Microsoft\Edge" },
        @{ Browser = "Edge (HKCU)";   Path = "HKCU:\Software\Policies\Microsoft\Edge" },
        @{ Browser = "Chrome (HKLM)"; Path = "HKLM:\SOFTWARE\Policies\Google\Chrome" },
        @{ Browser = "Chrome (HKCU)"; Path = "HKCU:\Software\Policies\Google\Chrome" }
    )
    $checkProps = @("HomepageLocation", "NewTabPageLocation", "DefaultSearchProviderSearchURL")

    foreach ($pr in $policyRoots) {
        if (-not (Test-Path $pr.Path)) { continue }
        $obj = Get-ItemProperty -Path $pr.Path -ErrorAction SilentlyContinue
        if ($obj) {
            foreach ($propName in $checkProps) {
                $val = [string]$obj.$propName
                if (-not [string]::IsNullOrWhiteSpace($val) -and $val -match $urlPat) {
                    $results.Add([PSCustomObject]@{
                        Kind    = "PolicyValue"
                        Browser = $pr.Browser
                        RegPath = $pr.Path
                        Name    = $propName
                        Value   = $val
                    })
                }
            }
        }

        $restoreSub = Join-Path $pr.Path "RestoreOnStartupURLs"
        if (Test-Path $restoreSub) {
            $subObj = Get-ItemProperty -Path $restoreSub -ErrorAction SilentlyContinue
            if ($subObj) {
                foreach ($sp in $subObj.PSObject.Properties) {
                    if ($sp.Name -in @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider")) { continue }
                    $sval = [string]$sp.Value
                    if (-not [string]::IsNullOrWhiteSpace($sval) -and $sval -match $urlPat) {
                        $results.Add([PSCustomObject]@{
                            Kind    = "PolicyValue"
                            Browser = "$($pr.Browser) 启动页"
                            RegPath = $restoreSub
                            Name    = $sp.Name
                            Value   = $sval
                        })
                    }
                }
            }
        }
    }

    # IE Start Page 劫持检测
    foreach ($iePath in @("HKCU:\Software\Microsoft\Internet Explorer\Main", "HKLM:\SOFTWARE\Microsoft\Internet Explorer\Main")) {
        if (-not (Test-Path $iePath)) { continue }
        $ieObj = Get-ItemProperty -Path $iePath -ErrorAction SilentlyContinue
        $spVal = if ($ieObj) { [string]$ieObj.'Start Page' } else { "" }
        if (-not [string]::IsNullOrWhiteSpace($spVal) -and $spVal -notmatch '(?i)^(about:blank|https?://(www\.)?(msn|bing|microsoft)\.com)' -and $spVal -match $urlPat) {
            $results.Add([PSCustomObject]@{
                Kind    = "IEStartPage"
                Browser = "IE/系统默认主页"
                RegPath = $iePath
                Name    = "Start Page"
                Value   = $spVal
            })
        }
    }

    return ,$results
}

function Get-BloatwareAuditReport {
    param(
        [Parameter(Mandatory = $true)]
        $Config
    )

    $rules = $Config.bloatwareRules
    $riskApps         = [System.Collections.Generic.List[PSCustomObject]]::new()
    $otherApps        = [System.Collections.Generic.List[PSCustomObject]]::new()
    $foundServices    = [System.Collections.Generic.List[PSCustomObject]]::new()
    $foundStartups    = [System.Collections.Generic.List[PSCustomObject]]::new()
    $foundTasks       = [System.Collections.Generic.List[PSCustomObject]]::new()
    $foundShortcuts   = [System.Collections.Generic.List[PSCustomObject]]::new()
    $hijackedBrowsers = [System.Collections.Generic.List[PSCustomObject]]::new()
    $foundProcesses   = [System.Collections.Generic.List[PSCustomObject]]::new()
    $wildFolders      = [System.Collections.Generic.List[PSCustomObject]]::new()
    $comMenus         = [System.Collections.Generic.List[PSCustomObject]]::new()
    $browserPolicies  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $scanErrors       = [System.Collections.Generic.List[string]]::new()

    if (-not $rules) {
        return [PSCustomObject]@{
            Apps = $riskApps; OtherApps = $otherApps; Services = $foundServices;
            Startups = $foundStartups; Tasks = $foundTasks; Shortcuts = $foundShortcuts;
            HijackedBrowsers = $hijackedBrowsers; Processes = $foundProcesses;
            WildFolders = $wildFolders; ComMenus = $comMenus; BrowserPolicies = $browserPolicies;
            TotalRiskCount = 0; TotalCount = 0; ScanErrors = $scanErrors
        }
    }

    # 1. 全机已安装软件扫描（覆盖 64/32 位 + HKLM/HKCU 全部卸载区）
    $uninstallRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    $seenNames = @{}
    $allNonProtected = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($root in $uninstallRoots) {
        $items = Get-ItemProperty -Path $root -ErrorAction SilentlyContinue
        foreach ($it in $items) {
            if ($it.SystemComponent -eq 1) { continue }
            $name = [string]$it.DisplayName
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $nameTrim = $name.Trim()
            if ($seenNames.ContainsKey($nameTrim.ToLowerInvariant())) { continue }

            $pub = [string]$it.Publisher
            $assess = Get-SoftwareRiskAssessment -Name $nameTrim -Publisher $pub -Rules $rules -InstallLocation ([string]$it.InstallLocation)
            if ($assess.Level -eq "PROTECTED") { continue }

            $seenNames[$nameTrim.ToLowerInvariant()] = $true
            $rawDate = [string]$it.InstallDate
            $entry = [PSCustomObject]@{
                Name                 = $nameTrim
                Level                = $assess.Level
                Category             = $assess.Reason
                Publisher            = $pub.Trim()
                InstallDateRaw       = $rawDate.Trim()
                InstallDateDisplay   = Format-InstallDateDisplay -RawDate $rawDate
                EstimatedSizeKB      = $it.EstimatedSize
                SizeDisplay          = Format-SizeDisplay -EstimatedSizeKB $it.EstimatedSize
                InstallLocation      = [string]$it.InstallLocation
                UninstallString      = [string]$it.UninstallString
                QuietUninstallString = [string]$it.QuietUninstallString
                RegPath              = $it.PSPath
            }
            $allNonProtected.Add($entry)
        }
    }

    # 捆绑全家桶时间戳聚类：同日安装 >= 3 款非白名单第三方软件时附加醒目标记
    $dateCountMap = @{}
    foreach ($e in $allNonProtected) {
        if ($e.InstallDateRaw -match '^\d{8}$') {
            if ($dateCountMap.ContainsKey($e.InstallDateRaw)) {
                $dateCountMap[$e.InstallDateRaw]++
            } else {
                $dateCountMap[$e.InstallDateRaw] = 1
            }
        }
    }
    foreach ($e in $allNonProtected) {
        if ($e.InstallDateRaw -match '^\d{8}$' -and $dateCountMap[$e.InstallDateRaw] -ge 3) {
            $e.Category = "$($e.Category) [ 同日扎堆疑似捆绑]"
        }
        if ($e.Level -in @("HIGH", "MEDIUM")) {
            $riskApps.Add($e)
        } elseif (-not [string]::IsNullOrWhiteSpace($e.UninstallString) -or -not [string]::IsNullOrWhiteSpace($e.QuietUninstallString)) {
            $otherApps.Add($e)
        }
    }

    # 按高危优先排序
    $sortedRisk = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($x in ($riskApps | Sort-Object @{Expression={if($_.Level -eq 'HIGH'){0}else{1}}}, Name)) { $sortedRisk.Add($x) }
    $riskApps = $sortedRisk

    # 2. 野生流氓巢穴目录扫描（突破不写注册表 Uninstall 盲区）
    $wildFolders = Get-RogueWildFolders -Config $Config

    # 3. 扫描后台流氓守护 Windows 服务（排除系统盘 System32/SysWOW64 原生服务）
    try {
        $svcs = Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {
            $_.PathName -and ($_.PathName -notmatch '(?i)\\Windows\\(System32|SysWOW64)\\')
        }
        foreach ($sv in $svcs) {
            $check = "$($sv.Name) $($sv.DisplayName) $($sv.PathName)"
            if (Test-IsProtectedSoftwareName -Text $check -Rules $rules) { continue }
            $hitCat = Match-BloatwareCategory -Text $check -Rules $rules
            if (-not $hitCat) {
                foreach ($pp in $rules.processPatterns) {
                    if ($check -match $pp) { $hitCat = "流氓后台守护服务"; break }
                }
            }
            if ($hitCat) {
                $foundServices.Add([PSCustomObject]@{
                    Name        = $sv.Name
                    DisplayName = $sv.DisplayName
                    State       = $sv.State
                    StartMode   = $sv.StartMode
                    PathName    = $sv.PathName
                    Category    = $hitCat
                })
            }
        }
    } catch {
        $scanErrors.Add("服务扫描失败：$($_.Exception.Message)")
    }

    # 4. 扫描开机自启动项 (注册表 Run + Startup 目录)
    $runKeys = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce"
    )
    foreach ($rk in $runKeys) {
        if (-not (Test-Path $rk)) { continue }
        try {
            $obj = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
            foreach ($prop in $obj.PSObject.Properties) {
                if ($prop.Name -in @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider")) { continue }
                $val = [string]$prop.Value
                $checkText = "$($prop.Name) $val"
                if (Test-IsProtectedSoftwareName -Text $checkText -Rules $rules) { continue }
                $cat = Match-BloatwareCategory -Text $checkText -Rules $rules
                if (-not $cat) {
                    foreach ($pp in $rules.processPatterns) {
                        if ($checkText -match $pp) { $cat = "流氓开机自启"; break }
                    }
                }
                if ($cat) {
                    $foundStartups.Add([PSCustomObject]@{
                        Type = "Registry"; Location = $rk; Name = $prop.Name; Value = $val; Category = $cat
                    })
                }
            }
        } catch {}
    }

    $startupDirs = @(
        [Environment]::GetFolderPath("Startup"),
        "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp"
    )
    foreach ($sd in $startupDirs) {
        if ($sd -and (Test-Path $sd)) {
            Get-ChildItem -Path $sd -File -ErrorAction SilentlyContinue | ForEach-Object {
                if (Test-IsProtectedSoftwareName -Text $_.BaseName -Rules $rules) { return }
                $cat = Match-BloatwareCategory -Text $_.BaseName -Rules $rules
                if ($cat) {
                    $foundStartups.Add([PSCustomObject]@{
                        Type = "File"; Location = $_.FullName; Name = $_.Name; Value = $_.FullName; Category = $cat
                    })
                }
            }
        }
    }

    # 5. 扫描后台定时复活计划任务
    try {
        $tasks = Get-ScheduledTask -ErrorAction Stop | Where-Object {
            $_.TaskPath -notlike "\Microsoft\Windows\*"
        }
        foreach ($t in $tasks) {
            $actionText = ""
            try { $actionText = ($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join " " } catch {}
            $fullText = "$($t.TaskPath)$($t.TaskName) $actionText"
            if (Test-IsProtectedSoftwareName -Text $fullText -Rules $rules) { continue }
            $cat = Match-BloatwareCategory -Text $fullText -Rules $rules
            if (-not $cat) {
                foreach ($pp in $rules.processPatterns) {
                    if ($fullText -match $pp) { $cat = "流氓复活计划任务"; break }
                }
            }
            if ($cat) {
                $foundTasks.Add([PSCustomObject]@{
                    TaskName = $t.TaskName; TaskPath = $t.TaskPath; State = [string]$t.State; Category = $cat; Action = $actionText.Trim()
                })
            }
        }
    } catch {
        $scanErrors.Add("计划任务扫描失败：$($_.Exception.Message)")
    }

    # 6. 全方位扫描桌面广告图标 + 浏览器快捷方式主页劫持（用户桌面 + 公共桌面 + 任务栏固定栏 + 开始菜单）
    $desktopDirs = @(
        [Environment]::GetFolderPath("Desktop"),
        [Environment]::GetFolderPath("CommonDesktopDirectory")
    ) | Where-Object { $_ -and (Test-Path $_) } | Sort-Object -Unique

    $browserShortcutScanDirs = @(
        [Environment]::GetFolderPath("Desktop"),
        [Environment]::GetFolderPath("CommonDesktopDirectory"),
        (Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs")
    ) | Where-Object { $_ -and (Test-Path $_) } | Sort-Object -Unique

    $wsh = $null
    try { $wsh = New-Object -ComObject WScript.Shell } catch {}

    # 6.1 桌面广告图标扫描
    foreach ($dd in $desktopDirs) {
        Get-ChildItem -Path $dd -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".lnk", ".url") } | ForEach-Object {
            if (Test-IsProtectedSoftwareName -Text $_.BaseName -Rules $rules) { return }
            $cat = Match-BloatwareCategory -Text $_.BaseName -Rules $rules
            if ($cat) {
                $foundShortcuts.Add([PSCustomObject]@{
                    Name = $_.Name; FullPath = $_.FullName; Category = $cat
                })
            }
        }
    }

    # 6.2 全方位浏览器快捷方式劫持扫描
    $seenLnk = @{}
    if ($wsh) {
        foreach ($bd in $browserShortcutScanDirs) {
            $isStartMenu = ($bd -match 'Start Menu\\Programs')
            $lnkFiles = if ($isStartMenu) {
                @(Get-LabItemsUnderRoot -Root $bd -FilesOnly | Where-Object { $_.Extension -ieq ".lnk" })
            } else {
                Get-ChildItem -Path $bd -Filter "*.lnk" -File -ErrorAction SilentlyContinue
            }
            foreach ($f in $lnkFiles) {
                if ($f.BaseName -notmatch '(?i)Chrome|Edge|Firefox|浏览器|Internet Explorer') { continue }
                $lKey = $f.FullName.ToLowerInvariant()
                if ($seenLnk.ContainsKey($lKey)) { continue }
                $seenLnk[$lKey] = $true
                try {
                    $lnk = $wsh.CreateShortcut($f.FullName)
                    if ($lnk.Arguments -and $lnk.Arguments -match $script:BrowserHijackUrlPattern) {
                        $hijackedBrowsers.Add([PSCustomObject]@{
                            Name      = $f.Name
                            FullPath  = $f.FullName
                            Arguments = $lnk.Arguments
                        })
                    }
                } catch {}
            }
        }
    }

    # 7. 扫描恶意浏览器组策略劫持与 COM 右键菜单注入
    $browserPolicies = Get-BrowserPolicyHijacks
    $comMenus = Get-ComContextMenuRogueEntries -Config $Config

    # 8. 扫描运行中的流氓进程（名称 + 可读取的进程路径）
    try {
        foreach ($p in (Get-Process -ErrorAction Stop)) {
            if ($p.Id -eq $PID -or $p.Id -le 4) { continue }
            $pName = $p.ProcessName
            $pPath = ""
            try { $pPath = [string]$p.Path } catch {}
            $checkText = "$pName $pPath"
            if (Test-IsProtectedSoftwareName -Text $checkText -Rules $rules) { continue }
            $matched = $false
            foreach ($pp in $rules.processPatterns) {
                if ($checkText -match $pp) { $matched = $true; break }
            }
            if (-not $matched -and (Match-BloatwareCategory -Text $checkText -Rules $rules)) {
                $matched = $true
            }
            if ($matched) {
                $foundProcesses.Add([PSCustomObject]@{ Id = $p.Id; Name = $pName; Path = $pPath })
            }
        }
    } catch {
        $scanErrors.Add("进程扫描失败：$($_.Exception.Message)")
    }

    $totalRisk = $riskApps.Count + $wildFolders.Count + $foundServices.Count + $foundStartups.Count + $foundTasks.Count + $foundShortcuts.Count + $hijackedBrowsers.Count + $browserPolicies.Count + $comMenus.Count + $foundProcesses.Count
    return [PSCustomObject]@{
        Apps             = $riskApps
        OtherApps        = $otherApps
        WildFolders      = $wildFolders
        Services         = $foundServices
        Startups         = $foundStartups
        Tasks            = $foundTasks
        Shortcuts        = $foundShortcuts
        HijackedBrowsers = $hijackedBrowsers
        BrowserPolicies  = $browserPolicies
        ComMenus         = $comMenus
        Processes        = $foundProcesses
        TotalRiskCount   = $totalRisk
        TotalCount       = $totalRisk
        ScanErrors       = $scanErrors
    }
}

function Parse-SelectionIndices {
    param(
        [string]$InputText,
        [int]$MaxIndex
    )
    $selected = [System.Collections.Generic.SortedSet[int]]::new()
    if ([string]::IsNullOrWhiteSpace($InputText)) { return @() }
    foreach ($token in ($InputText -split '[,，\s]+')) {
        $t = $token.Trim()
        if ($t -match '^(\d+)-(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($a -gt $b) { $tmp = $a; $a = $b; $b = $tmp }
            for ($i = $a; $i -le $b; $i++) {
                if ($i -ge 1 -and $i -le $MaxIndex) { [void]$selected.Add($i) }
            }
        } elseif ($t -match '^\d+$') {
            $v = [int]$t
            if ($v -ge 1 -and $v -le $MaxIndex) { [void]$selected.Add($v) }
        }
    }
    return @($selected)
}

function Stop-ProcessesInDirectory {
    param([string]$InstallDir)
    if ([string]::IsNullOrWhiteSpace($InstallDir) -or -not (Test-Path $InstallDir)) { return }
    Initialize-LabProcNative
    try {
        $normDir = ([System.IO.Path]::GetFullPath($InstallDir)).TrimEnd('\').ToLowerInvariant()
        if ($normDir.Split('\').Count -lt 3) { return }

        $targets = [System.Collections.Generic.List[object]]::new()
        foreach ($proc in (Get-Process -ErrorAction SilentlyContinue)) {
            if ($proc.Id -eq $PID -or $proc.Id -le 4) { continue }
            $pPath = ""
            try { $pPath = $proc.Path } catch {}
            if ($pPath -and $pPath.ToLowerInvariant().StartsWith($normDir + '\')) {
                $targets.Add($proc)
            }
        }
        if ($targets.Count -eq 0) { return }

        # 第一轮：使用 ntdll.dll::NtSuspendProcess 毫秒级批量冻结全部目标进程，彻底破除双进程互保复活
        foreach ($tp in $targets) {
            try {
                if ($tp.Handle -ne [IntPtr]::Zero -and ("LabProcNative" -as [type])) {
                    [void][LabProcNative]::NtSuspendProcess($tp.Handle)
                }
            } catch {}
        }

        # 第二轮：逐一端掉整个已冻结的进程树
        $verified = 0
        foreach ($tp in $targets) {
            try {
                & taskkill.exe /F /T /PID $tp.Id 2>$null | Out-Null
                Start-Sleep -Milliseconds 200
                if (-not (Get-Process -Id $tp.Id -ErrorAction SilentlyContinue)) {
                    $verified++
                    Write-LabLog "已冻结并强杀软件进程树: $($tp.ProcessName) (PID=$($tp.Id))" "OK"
                } else {
                    Write-LabLog "进程仍在运行，可能受驱动保护或权限不足: $($tp.ProcessName) (PID=$($tp.Id))" "WARN"
                }
            } catch {
                Write-LabLog "终止进程失败 $($tp.ProcessName)：$($_.Exception.Message)" "WARN"
            }
        }
        return $verified
    } catch {
        Write-LabLog "扫描安装目录进程失败：$($_.Exception.Message)" "WARN"
        return 0
    }
}

function Get-LabSharedInstallLocationOwners {
    param([string]$TargetDir, [string]$OwnerName = "")
    $owners = [System.Collections.Generic.List[string]]::new()
    try {
        $normTarget = ([System.IO.Path]::GetFullPath($TargetDir)).TrimEnd('\').ToLowerInvariant()
    } catch { return @($owners) }
    $roots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rootPath in $roots) {
        foreach ($it in @(Get-ItemProperty -Path $rootPath -ErrorAction SilentlyContinue)) {
            $name = [string]$it.DisplayName
            $loc = [string]$it.InstallLocation
            if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($loc)) { continue }
            if ($OwnerName -and $name.Trim() -ieq $OwnerName.Trim()) { continue }
            try { $normLoc = ([System.IO.Path]::GetFullPath($loc.Trim().Trim('"'))).TrimEnd('\').ToLowerInvariant() } catch { continue }
            if ($normLoc -eq $normTarget -or $normLoc.StartsWith($normTarget + '\') -or $normTarget.StartsWith($normLoc + '\')) {
                if ($owners -notcontains $name.Trim()) { $owners.Add($name.Trim()) }
            }
        }
    }
    return @($owners)
}

function Test-LabSafeDeleteDirectory {
    param([string]$TargetDir, [string]$OwnerName = "")
    $result = [PSCustomObject]@{ Allowed = $false; Reason = ""; NormalizedPath = "" }
    if ([string]::IsNullOrWhiteSpace($TargetDir)) { $result.Reason = "删除目标为空"; return $result }
    $raw = $TargetDir.Trim().Trim('"')
    if ($raw -match '[\*\?\[\]]') { $result.Reason = "删除目标含通配符字符，拒绝展开删除：$raw"; return $result }
    if ($raw -match '%[^%]+%' -or $raw -match '\$env:') { $result.Reason = "删除目标含未展开环境变量，拒绝：$raw"; return $result }
    if ($raw -notmatch '^[A-Za-z]:\\') { $result.Reason = "删除目标不是本地绝对路径，拒绝：$raw"; return $result }
    try { $full = ([System.IO.Path]::GetFullPath($raw)).TrimEnd('\') } catch {
        $result.Reason = "删除目标路径无法规范化：$($_.Exception.Message)"; return $result
    }
    $result.NormalizedPath = $full
    $allowedRoots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $matchedRoot = $null
    foreach ($allowed in $allowedRoots) {
        $rootFull = ([System.IO.Path]::GetFullPath($allowed)).TrimEnd('\')
        if ($full.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) { $matchedRoot = $rootFull; break }
    }
    if (-not $matchedRoot) {
        $result.Reason = "删除目标不在允许根（Program Files/ProgramData/AppData）之下，拒绝整目录删除：$full"
        return $result
    }
    $relative = $full.Substring($matchedRoot.Length).TrimStart('\')
    $segments = @($relative -split '\\' | Where-Object { $_ })
    if ($segments.Count -lt 1) { $result.Reason = "删除目标过浅，拒绝：$full"; return $result }
    # 已知共享厂商根目录整棵删除会误伤同厂商其他软件（如 Kingsoft 下的 WPS）。
    $sharedVendorRoots = @("Kingsoft","Microsoft","Google","Tencent","Adobe","JetBrains","VMware","Common Files","WindowsApps")
    if ($segments.Count -eq 1 -and $sharedVendorRoots -contains $segments[0]) {
        $result.Reason = "删除目标是共享厂商目录 $full，只允许删软件自身子目录，已拒绝整棵删除"
        return $result
    }
    if (Test-Path -LiteralPath $full) {
        if (Test-LabReparsePoint -Path $full) {
            $result.Reason = "删除目标本身是重解析点/链接，拒绝穿透删除：$full"; return $result
        }
    }
    $sharers = @(Get-LabSharedInstallLocationOwners -TargetDir $full -OwnerName $OwnerName)
    if ($sharers.Count -gt 0) {
        $result.Reason = "目录 $full 还被其他已安装软件共用（$($sharers -join '、')），拒绝整目录删除"
        return $result
    }
    $result.Allowed = $true
    $result.Reason = "允许根 $matchedRoot 下的软件自身目录"
    return $result
}

function Remove-DirectoryForceWithTrash {
    param(
        [string]$TargetDir,
        [ref]$UsedTrashRef,
        [string]$OwnerName = ""
    )
    if ([string]::IsNullOrWhiteSpace($TargetDir) -or -not (Test-Path -LiteralPath $TargetDir)) { return [int64]0 }
    $check = Test-LabSafeDeleteDirectory -TargetDir $TargetDir -OwnerName $OwnerName
    if (-not $check.Allowed) {
        Write-LabLog "拒绝删除目录：$($check.Reason)" "WARN"
        return [int64]0
    }
    $target = $check.NormalizedPath
    try {
        # 先只摘除内部重解析点链接本身，绝不穿透到链接目标。
        foreach ($link in @(Get-LabItemsUnderRoot -Root $target -IncludeReparseItems |
            Where-Object { $_.Attributes -band [System.IO.FileAttributes]::ReparsePoint })) {
            try {
                if ($link.PSIsContainer) { [System.IO.Directory]::Delete($link.FullName, $false) }
                else { [System.IO.File]::Delete($link.FullName) }
                Write-LabLog "已摘除目录内重解析点链接（未穿透目标）：$($link.FullName)" "WARN"
            } catch {
                Write-LabLog "目录内重解析点无法安全摘除，拒绝递归删除：$($link.FullName)" "WARN"
                return [int64]0
            }
        }
        $bytesBefore = Get-DirectorySizeBytes -Path $target
        Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue

        if (Test-Path -LiteralPath $target) {
            $trashDir = Join-Path $env:TEMP "labboost_trash"
            if (-not (Test-Path -LiteralPath $trashDir)) { New-Item -ItemType Directory -Path $trashDir -Force | Out-Null }
            $lockedFiles = Get-LabItemsUnderRoot -Root $target -FilesOnly
            foreach ($lf in $lockedFiles) {
                if ($lf.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                try {
                    Remove-Item -LiteralPath $lf.FullName -Force -ErrorAction Stop
                } catch {
                    try {
                        $trashName = ($lf.Name + "_" + [guid]::NewGuid().ToString("N").Substring(0, 6) + ".labboost_del")
                        Move-Item -LiteralPath $lf.FullName -Destination (Join-Path $trashDir $trashName) -Force -ErrorAction Stop
                        if ($UsedTrashRef) { $UsedTrashRef.Value = $true }
                    } catch {}
                }
            }
            Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue
        }

        $bytesAfter = if (Test-Path -LiteralPath $target) { Get-DirectorySizeBytes -Path $target } else { [int64]0 }
        $freed = $bytesBefore - $bytesAfter
        if ($freed -lt 0) { $freed = [int64]0 }
        return $freed
    } catch {
        return [int64]0
    }
}


function Invoke-UninstallEntrySmart {
    param($App, [int]$TimeoutSec = 90)
    $cmdLine = if (-not [string]::IsNullOrWhiteSpace($App.QuietUninstallString)) { $App.QuietUninstallString.Trim() } else { [string]$App.UninstallString }
    $cmdLine = $cmdLine.Trim()
    if ([string]::IsNullOrWhiteSpace($cmdLine)) {
        return [PSCustomObject]@{ Success = $false; Reason = "没有登记卸载命令" }
    }
    Write-LabLog "正在卸载 [$($App.Name)] ..." "INFO"
    if ($cmdLine -match '(?i)(^|[\\"\s])(rundll32|cmd|powershell|pwsh|mshta|wscript|cscript|regsvr32)(\.exe)?([\s"]|$)' -and $cmdLine -notmatch '(?i)msiexec') {
        return [PSCustomObject]@{ Success = $false; Reason = "拒绝执行解释器型卸载串（注册表卸载串不可信，需人工核查）" }
    }
    if ($cmdLine -match '(?i)msiexec' -and $cmdLine -notmatch '(\{[0-9A-Fa-f\-]{36}\})') {
        return [PSCustomObject]@{ Success = $false; Reason = "msiexec 卸载串缺少产品 GUID，拒绝执行任意参数" }
    }
    try {
        if ($cmdLine -match '(?i)msiexec(?:\.exe)?' -and $cmdLine -match '(\{[0-9A-Fa-f\-]{36}\})') {
            $guid = $Matches[1]
            $p = Start-Process -FilePath "msiexec.exe" -ArgumentList @("/x", $guid, "/qn", "/norestart") -PassThru -ErrorAction Stop
            if (-not $p.WaitForExit($TimeoutSec * 1000)) {
                & taskkill.exe /F /T /PID $p.Id 2>$null | Out-Null
                return [PSCustomObject]@{ Success = $false; Reason = "MSI 卸载超过 ${TimeoutSec}s，可能等待手动确认或被驱动保护拦截" }
            }
            $ok = $p.ExitCode -in @(0, 1605, 3010)
            return [PSCustomObject]@{ Success = $ok; Reason = "MSI 退出码 $($p.ExitCode)" }
        }
        $exePath = ""; $extraArgs = ""
        if ($cmdLine.StartsWith('"')) {
            if ($cmdLine -match '^"([^"]+)"\s*(.*)$') { $exePath = $Matches[1]; $extraArgs = $Matches[2] }
        } else {
            # 未加引号且路径含空格时，取最长存在的 .exe 前缀。
            $exeMatches = [regex]::Matches($cmdLine, '(?i)\.exe(?=\s|$)')
            for ($i = $exeMatches.Count - 1; $i -ge 0; $i--) {
                $candidate = $cmdLine.Substring(0, $exeMatches[$i].Index + 4)
                if (Test-Path $candidate -PathType Leaf) {
                    $exePath = $candidate
                    $extraArgs = $cmdLine.Substring($exeMatches[$i].Index + 4).Trim()
                    break
                }
            }
            if (-not $exePath -and $cmdLine -match '^(\S+\.exe)\s*(.*)$') { $exePath = $Matches[1]; $extraArgs = $Matches[2] }
            if (-not $exePath) { $exePath = $cmdLine }
        }
        if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            return [PSCustomObject]@{ Success = $false; Reason = "原卸载程序缺失：$exePath" }
        }
        # C2: 注册表卸载串不是可信命令。拒绝解释器型卸载器与 shell 注入形态，
        # 并要求卸载器位于该软件 InstallLocation 内或带有效签名。
        $exeLeafLower = (Split-Path $exePath -Leaf).ToLowerInvariant()
        $interpreterLeaves = @("rundll32.exe","cmd.exe","powershell.exe","pwsh.exe","mshta.exe","wscript.exe","cscript.exe","regsvr32.exe","conhost.exe","explorer.exe","msiexec.exe","reg.exe","schtasks.exe","sc.exe")
        if ($interpreterLeaves -contains $exeLeafLower) {
            return [PSCustomObject]@{ Success = $false; Reason = "拒绝执行解释器/系统工具型卸载串：$exeLeafLower（注册表卸载串不可信，需人工核查）" }
        }
        if ($exeLeafLower -notlike "*.exe") {
            return [PSCustomObject]@{ Success = $false; Reason = "卸载器不是 .exe，拒绝执行：$exePath" }
        }
        if ($extraArgs -match '(?i)(powershell|pwsh|cmd\.exe|mshta|rundll32|wscript|cscript|https?://|-enc(odedcommand)?\b|/c\s|&&|\|\||[;<>^`])') {
            return [PSCustomObject]@{ Success = $false; Reason = "卸载参数含解释器/URL/shell 操作符形态，拒绝执行：$extraArgs" }
        }
        $inInstallLocation = $false
        if (-not [string]::IsNullOrWhiteSpace([string]$App.InstallLocation)) {
            $inInstallLocation = Test-LabPathUnderRoot -Path $exePath -Root ([string]$App.InstallLocation)
        }
        $uninstallerSigned = $false
        try {
            $sig = Get-AuthenticodeSignature -LiteralPath $exePath -ErrorAction Stop
            $uninstallerSigned = ([string]$sig.Status -eq "Valid")
        } catch {}
        if (-not $inInstallLocation -and -not $uninstallerSigned) {
            return [PSCustomObject]@{ Success = $false; Reason = "卸载器不在该软件 InstallLocation 内且无有效签名，拒绝以管理员身份执行：$exePath" }
        }
        if ([string]::IsNullOrWhiteSpace($App.QuietUninstallString)) {
            $exeLeaf = (Split-Path $exePath -Leaf).ToLowerInvariant()
            if ($exeLeaf -like "unins00*.exe") {
                if ($extraArgs -notmatch 'VERYSILENT|SILENT') { $extraArgs = "$extraArgs /VERYSILENT /NORESTART /SUPPRESSMSGBOXES".Trim() }
            } elseif ($extraArgs -notmatch '/S(\s|$)|/silent|-silent|/qn') {
                $extraArgs = "$extraArgs /S".Trim()
            }
        }
        $p = if ([string]::IsNullOrWhiteSpace($extraArgs)) {
            Start-Process -FilePath $exePath -PassThru -ErrorAction Stop
        } else {
            Start-Process -FilePath $exePath -ArgumentList $extraArgs -PassThru -ErrorAction Stop
        }
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            & taskkill.exe /F /T /PID $p.Id 2>$null | Out-Null
            return [PSCustomObject]@{ Success = $false; Reason = "卸载超过 ${TimeoutSec}s，可能有挽留弹窗、手动确认或驱动保护" }
        }
        $ok = $p.ExitCode -in @(0, 3010)
        return [PSCustomObject]@{ Success = $ok; Reason = "卸载器退出码 $($p.ExitCode)" }
    } catch {
        return [PSCustomObject]@{ Success = $false; Reason = "调用卸载器异常：$($_.Exception.Message)" }
    }
}


function Remove-SingleBloatwareAppDeep {
    param($App, [ref]$NeedsExplorerRestartRef, [int]$TimeoutSec = 90)
    $installDir = [string]$App.InstallLocation
    if ([string]::IsNullOrWhiteSpace($installDir) -and $App.UninstallString -match '"?([A-Za-z]:\\[^"]+?\\)[^\\"]+\.exe') {
        $installDir = $Matches[1]
    }
    $bytesBefore = [int64]0
    $deleteCheck = $null
    if (-not [string]::IsNullOrWhiteSpace($installDir) -and (Test-Path -LiteralPath $installDir -PathType Container)) {
        $deleteCheck = Test-LabSafeDeleteDirectory -TargetDir $installDir -OwnerName ([string]$App.Name)
        $bytesBefore = Get-DirectorySizeBytes -Path $installDir
        if ($deleteCheck.Allowed) {
            [void](Stop-ProcessesInDirectory -InstallDir $installDir)
        } else {
            Write-LabLog "安装目录不满足安全删除条件，将只运行卸载器不整目录删除：$($deleteCheck.Reason)" "WARN"
        }
    }
    $uninstall = Invoke-UninstallEntrySmart -App $App -TimeoutSec $TimeoutSec
    $usedTrash = $false
    if (-not [string]::IsNullOrWhiteSpace($installDir) -and (Test-Path -LiteralPath $installDir)) {
        if ($deleteCheck -and $deleteCheck.Allowed) {
            [void](Stop-ProcessesInDirectory -InstallDir $installDir)
            [void](Remove-DirectoryForceWithTrash -TargetDir $installDir -UsedTrashRef ([ref]$usedTrash) -OwnerName ([string]$App.Name))
        }
        if ($usedTrash -and $NeedsExplorerRestartRef) { $NeedsExplorerRestartRef.Value = $true }
    }
    $bytesAfter = if (-not [string]::IsNullOrWhiteSpace($installDir) -and (Test-Path $installDir -PathType Container)) { Get-DirectorySizeBytes -Path $installDir } else { [int64]0 }
    $freedBytes = [math]::Max([int64]0, $bytesBefore - $bytesAfter)
    if ($freedBytes -gt 0) { $script:LabStats.DiskFreedMB += [math]::Round($freedBytes / 1MB, 2) }
    if ($App.RegPath -and (Test-Path $App.RegPath) -and ([string]::IsNullOrWhiteSpace($installDir) -or -not (Test-Path $installDir))) {
        try { Remove-Item -Path $App.RegPath -Recurse -Force -ErrorAction Stop } catch {
            Write-LabLog "清理僵尸卸载注册表项失败 [$($App.Name)]：$($_.Exception.Message)" "WARN"
        }
    }
    $residuals = [System.Collections.Generic.List[string]]::new()
    if ($App.RegPath -and (Test-Path $App.RegPath)) { $residuals.Add("卸载注册表项仍存在") }
    if (-not [string]::IsNullOrWhiteSpace($installDir) -and (Test-Path -LiteralPath $installDir)) { $residuals.Add("安装目录仍存在：$installDir" + $(if ($deleteCheck -and -not $deleteCheck.Allowed) { "（安全校验拒绝整目录删除：$($deleteCheck.Reason)）" } else { "" })) }
    if ($residuals.Count -eq 0) {
        Write-LabLog "已验证卸载干净: $($App.Name)（$($uninstall.Reason)）" "OK"
        return [PSCustomObject]@{ Success = $true; Status = "Success"; Reason = $uninstall.Reason; Residuals = @() }
    }
    $reason = "$($uninstall.Reason)；残留：$($residuals -join '；')。可能原因：驱动保护、权限不足、文件占用、需重启或手动确认"
    Write-LabLog "卸载未完全干净 [$($App.Name)]：$reason" "WARN"
    return [PSCustomObject]@{ Success = $false; Status = "Residual"; Reason = $reason; Residuals = $residuals.ToArray() }
}

function Repair-HijackedBrowserShortcuts {
    param($HijackedList)
    if (-not $HijackedList -or $HijackedList.Count -eq 0) { return 0 }
    $fixed = 0
    try {
        $wsh = New-Object -ComObject WScript.Shell
        foreach ($item in $HijackedList) {
            try {
                $lnk = $wsh.CreateShortcut($item.FullPath)
                $lnk.Arguments = ""
                $lnk.Save()
                $verifyLnk = $wsh.CreateShortcut($item.FullPath)
                if ([string]::IsNullOrWhiteSpace([string]$verifyLnk.Arguments)) {
                    Write-LabLog "已斩断浏览器快捷方式主页劫持尾巴: $($item.Name)" "OK"
                    $fixed++
                } else {
                    Write-LabLog "浏览器快捷方式参数复查仍存在: $($item.Name)" "WARN"
                }
            } catch {
                Write-LabLog "修复浏览器快捷方式失败 $($item.Name)：$($_.Exception.Message)" "WARN"
            }
        }
    } catch {
        Write-LabLog "浏览器快捷方式修复异常：$($_.Exception.Message)" "WARN"
    }
    return $fixed
}

function Repair-BrowserPolicyHijack {
    param($PolicyList = $null, [switch]$ConfirmHighRisk)
    if ($null -eq $PolicyList) {
        $PolicyList = Get-BrowserPolicyHijacks
    }
    if (-not $PolicyList -or $PolicyList.Count -eq 0) { return 0 }

    $fixed = 0
    foreach ($item in $PolicyList) {
        if ($item.RegPath -like "HKLM:*" -and -not $ConfirmHighRisk) {
            Write-LabLog "HKLM 浏览器策略项需单独确认（-ConfirmHighRisk），已跳过：$($item.RegPath)\$($item.Name) = $($item.Value)" "WARN"
            continue
        }
        try {
            if ($item.Kind -eq "IEStartPage") {
                Set-ItemProperty -Path $item.RegPath -Name "Start Page" -Value "about:blank" -Force -ErrorAction Stop
                if ((Get-ItemProperty -Path $item.RegPath -Name "Start Page" -ErrorAction Stop)."Start Page" -eq "about:blank") { $fixed++ }
            } else {
                Remove-ItemProperty -Path $item.RegPath -Name $item.Name -Force -ErrorAction Stop
                $left = Get-ItemProperty -Path $item.RegPath -ErrorAction SilentlyContinue
                if (-not $left -or -not $left.PSObject.Properties[$item.Name]) { $fixed++ }
            }
        } catch {
            Write-LabLog "清理浏览器组策略项失败 ($($item.RegPath)\$($item.Name)): $($_.Exception.Message)" "DEBUG"
        }
    }
    return $fixed
}

function Repair-ArchiveFileAssociations {
    $sevenZipFm = "C:\Program Files\7-Zip\7zFM.exe"
    if (-not (Test-Path $sevenZipFm)) { return }

    Write-LabLog "正在夺回压缩包文件关联，将 .zip/.rar/.7z/.tar/.gz 统一交由免费清爽的 7-Zip 打开..." "INFO"
    $exts = @(".zip", ".rar", ".7z", ".tar", ".gz", ".bz2", ".xz")
    $fixedCount = 0

    try {
        foreach ($ext in $exts) {
            $cleanExt = $ext.TrimStart('.')
            $progId = "LabBoost.7Zip.$cleanExt"

            $progKey = "HKCU:\Software\Classes\$progId"
            $cmdKey  = "$progKey\shell\open\command"
            $iconKey = "$progKey\DefaultIcon"
            if (-not (Test-Path $cmdKey)) { New-Item -Path $cmdKey -Force | Out-Null }
            if (-not (Test-Path $iconKey)) { New-Item -Path $iconKey -Force | Out-Null }

            Set-ItemProperty -Path $progKey -Name "(Default)" -Value "7-Zip $cleanExt 压缩文件" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $iconKey -Name "(Default)" -Value "`"C:\Program Files\7-Zip\7z.dll`",0" -Force -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $cmdKey  -Name "(Default)" -Value "`"$sevenZipFm`" `"%1`"" -Force -ErrorAction SilentlyContinue

            $extClassKey = "HKCU:\Software\Classes\$ext"
            if (-not (Test-Path $extClassKey)) { New-Item -Path $extClassKey -Force | Out-Null }
            Set-ItemProperty -Path $extClassKey -Name "(Default)" -Value $progId -Force -ErrorAction SilentlyContinue

            $openWithKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$ext\OpenWithProgids"
            if (Test-Path $openWithKey) {
                $owObj = Get-ItemProperty -Path $openWithKey -ErrorAction SilentlyContinue
                foreach ($p in $owObj.PSObject.Properties) {
                    if ($p.Name -match 'HaoZip|KuaiZip|360Zip|2345|ZipMaster|QuickZip|WinZip|KZip|WanNeng|JieYa|FastZip') {
                        Remove-ItemProperty -Path $openWithKey -Name $p.Name -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            $ucKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$ext\UserChoice"
            if (Test-Path $ucKey) {
                $ucProg = (Get-ItemProperty -Path $ucKey -Name "ProgId" -ErrorAction SilentlyContinue).ProgId
                if ($ucProg -and $ucProg -match 'HaoZip|KuaiZip|360Zip|2345|ZipMaster|QuickZip|WinZip|KZip|WanNeng|JieYa|FastZip') {
                    Remove-Item -Path $ucKey -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            $verifyProg = (Get-ItemProperty -Path $extClassKey -ErrorAction SilentlyContinue).'(default)'
            if ($verifyProg -eq $progId) { $fixedCount++ }
        }

        if (Test-IsAdministrator) {
            & cmd.exe /c "ftype LabBoost7Zip=`"$sevenZipFm`" `"%1`"" 2>$null | Out-Null
            foreach ($ext in @(".rar", ".7z")) {
                & cmd.exe /c "assoc $ext=LabBoost7Zip" 2>$null | Out-Null
            }
        }

        Write-LabLog "已清除收费压缩软件劫持，将 $fixedCount 种压缩格式关联恢复给免费零广告的 7-Zip！" "OK"
        $script:LabStats.OptimizationsDone.Add("压缩包关联夺回(7-Zip)")
    } catch {
        Write-LabLog "修复压缩包文件关联跳过受保护项: $($_.Exception.Message)" "DEBUG"
    }
}

function Clear-BloatwareContextMenuEntries {
    param(
        $Config,
        [ref]$ComCleanedRef
    )
    $rules = $Config.bloatwareRules
    if (-not $rules) { return 0 }

    $removed = 0
    $shellRoots = @(
        "HKCU:\Software\Classes\*\shell",
        "HKCU:\Software\Classes\Directory\shell",
        "HKCU:\Software\Classes\Directory\Background\shell",
        "HKLM:\SOFTWARE\Classes\*\shell",
        "HKLM:\SOFTWARE\Classes\Directory\shell",
        "HKLM:\SOFTWARE\Classes\Directory\Background\shell"
    )

    foreach ($sr in $shellRoots) {
        if (-not (Test-Path -LiteralPath $sr)) { continue }
        Get-ChildItem -LiteralPath $sr -ErrorAction SilentlyContinue | ForEach-Object {
            $subName = $_.PSChildName
            $disp = (Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).'(default)'
            if (Test-IsProtectedSoftwareName -Text "$subName $disp" -Rules $rules) { return }
            if (Match-BloatwareCategory -Text "$subName $disp" -Rules $rules) {
                try {
                    Remove-Item -LiteralPath $_.PSPath -Recurse -Force -ErrorAction Stop
                    if (-not (Test-Path -LiteralPath $_.PSPath)) { $removed++ }
                    Write-LabLog "已清除流氓右键菜单项: $subName" "OK"
                } catch {}
            }
        }
    }

    # 深层清除 COM 右键菜单注入 (shellex\ContextMenuHandlers)
    $comEntries = Get-ComContextMenuRogueEntries -Config $Config
    foreach ($ce in $comEntries) {
        try {
            if (Test-Path -LiteralPath $ce.RegPath) {
                Remove-Item -LiteralPath $ce.RegPath -Recurse -Force -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $ce.RegPath)) { $removed++ }
                if ($ComCleanedRef) { $ComCleanedRef.Value = $true }
                Write-LabLog "已清除深层 COM 右键注入: $($ce.Name) [$($ce.Category)]" "OK"
            }
        } catch {}
    }

    return $removed
}

function Invoke-SoftDebloatKeepApps {
    Write-LabLog "正在执行保留软件“温和去弹窗净身手术”（不动主体办公/打字，专杀独立广告弹窗）..." "INFO"
    $actions = 0

    # 1. WPS Office 温和去弹窗（保留 wps.exe/et.exe/wpp.exe 办公进程）
    try {
        $wpsReg = "HKCU:\Software\Kingsoft\Office\6.0\plugins\officespace\flogin"
        if (Test-Path "HKCU:\Software\Kingsoft\Office\6.0") {
            if (-not (Test-Path $wpsReg)) { New-Item -Path $wpsReg -Force | Out-Null }
            Set-ItemProperty -Path $wpsReg -Name "enableForceLoginForFirstInstallDevice" -Value "false" -Type String -Force -ErrorAction SilentlyContinue
            $wpsHome = "HKCU:\Software\Kingsoft\Office\6.0\Common\wpshome"
            if (-not (Test-Path $wpsHome)) { New-Item -Path $wpsHome -Force | Out-Null }
            Set-ItemProperty -Path $wpsHome -Name "disable_recommend" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
            Write-LabLog "已关闭 WPS Office 云端热点广告与推荐弹窗配置（保留正常办公功能）" "OK"
            $actions++
        }

        $wpsTasks = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
            $_.TaskName -match '(?i)WpsUpdateTask|WpsExternal'
        }
        foreach ($wt in $wpsTasks) {
            try {
                Disable-ScheduledTask -TaskPath $wt.TaskPath -TaskName $wt.TaskName -ErrorAction SilentlyContinue | Out-Null
                Unregister-ScheduledTask -TaskPath $wt.TaskPath -TaskName $wt.TaskName -Confirm:$false -ErrorAction SilentlyContinue
                Write-LabLog "已移除 WPS 广告推广计划任务: $($wt.TaskName)" "OK"
                $actions++
            } catch {}
        }

        foreach ($wpName in @("wpscenter", "kwpsad")) {
            Get-Process -Name $wpName -ErrorAction SilentlyContinue | ForEach-Object {
                & taskkill.exe /F /T /PID $_.Id 2>$null | Out-Null
                Write-LabLog "已终止 WPS 独立广告弹窗进程: $($_.ProcessName)" "OK"
                $actions++
            }
        }
    } catch {}

    # 2. 国产输入法（搜狗/百度/QQ）温和去新闻弹窗（绝不触碰 .ime 核心和词库进程）
    try {
        $imePopExes = @("SGNews.exe", "SohuNews.exe", "BPNews.exe")
        foreach ($pn in @("SGNews", "SohuNews", "BPNews")) {
            Get-Process -Name $pn -ErrorAction SilentlyContinue | ForEach-Object {
                & taskkill.exe /F /T /PID $_.Id 2>$null | Out-Null
                Write-LabLog "已终止输入法独立新闻弹窗进程: $($_.ProcessName)" "OK"
                $actions++
            }
        }

        $imeSearchDirs = @(
            (Join-Path ${env:ProgramFiles(x86)} "SogouInput"),
            (Join-Path $env:ProgramFiles "SogouInput"),
            (Join-Path ${env:ProgramFiles(x86)} "Baidu\BaiduPinyin"),
            (Join-Path $env:ProgramFiles "Baidu\BaiduPinyin"),
            (Join-Path $env:LOCALAPPDATA "SogouInput")
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path $_ -PathType Container) }

        foreach ($dir in $imeSearchDirs) {
            foreach ($targetExe in $imePopExes) {
                Get-LabItemsUnderRoot -Root $dir -FilesOnly | Where-Object { $_.Name -ieq $targetExe } | ForEach-Object {
                    try {
                        Rename-Item -Path $_.FullName -NewName ($_.Name + ".bak_labboost") -Force -ErrorAction Stop
                        Write-LabLog "已温和禁用输入法新闻弹窗模块: $($_.Name)（保留正常打字）" "OK"
                        $actions++
                    } catch {}
                }
            }
        }
    } catch {}

    # 3. 独立桌面右下角弹窗刺客通杀
    try {
        $popAssassins = @("MiniNews", "2345MiniPage", "360DayPop", "LuDaShiPreview", "HotNews", "PopWnd")
        foreach ($pa in $popAssassins) {
            Get-Process -Name $pa -ErrorAction SilentlyContinue | ForEach-Object {
                & taskkill.exe /F /T /PID $_.Id 2>$null | Out-Null
                Write-LabLog "已精准斩杀右下角独立广告弹窗刺客: $($_.ProcessName) (PID=$($_.Id))" "OK"
                $actions++
            }
        }
    } catch {}

    if ($actions -eq 0) {
        Write-LabLog "保留软件弹窗检测完成：当前未发现活动中的 WPS/输入法广告弹窗模块" "OK"
    }
    return $actions
}

function Enable-BloatwareIfeoShield {
    param($Config)

    if (-not (Test-IsAdministrator)) {
        Write-LabLog "开启内核级 IFEO 流氓免疫护盾需要管理员权限，已跳过" "WARN"
        return 0
    }
    if (-not $Config -or -not $Config.bloatwareRules -or -not $Config.bloatwareRules.ifeoBlockExecutables) {
        return 0
    }

    $ifeoRoot = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
    $nullDebugger = "$env:SystemRoot\System32\systray.exe"
    $count = 0

    foreach ($exeName in $Config.bloatwareRules.ifeoBlockExecutables) {
        if ([string]::IsNullOrWhiteSpace($exeName)) { continue }
        $keyPath = Join-Path $ifeoRoot $exeName.Trim()
        try {
            if (-not (Test-Path $keyPath)) {
                New-Item -Path $keyPath -Force | Out-Null
            }
            Set-ItemProperty -Path $keyPath -Name "Debugger" -Value $nullDebugger -Type String -Force -ErrorAction Stop
            Set-ItemProperty -Path $keyPath -Name "LabBoostManaged" -Value 1 -Type DWord -Force -ErrorAction Stop
            if ((Get-ItemProperty -Path $keyPath -Name "Debugger" -ErrorAction Stop).Debugger -eq $nullDebugger) { $count++ }
        } catch {}
    }

    if ($count -gt 0) {
        Write-LabLog "[OK]  内核级 IFEO 流氓免疫护盾已开启：已为 $count 个纯流氓/广告弹窗程序建立零弹窗静默拦截！" "OK"
        $script:LabStats.OptimizationsDone.Add("IFEO流氓免疫护盾(${count}项)")
    }
    return $count
}

function Disable-BloatwareIfeoShield {
    if (-not (Test-IsAdministrator)) {
        Write-LabLog "解除 IFEO 流氓免疫护盾需要管理员权限" "WARN"
        return 0
    }

    $ifeoRoot = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
    if (-not (Test-Path $ifeoRoot)) { return 0 }

    $removed = 0
    Get-ChildItem -Path $ifeoRoot -ErrorAction SilentlyContinue | ForEach-Object {
        $p = $_.PSPath
        $obj = Get-ItemProperty -Path $p -ErrorAction SilentlyContinue
        if ($obj -and $obj.LabBoostManaged -eq 1) {
            try {
                Remove-ItemProperty -Path $p -Name "Debugger" -Force -ErrorAction SilentlyContinue
                Remove-ItemProperty -Path $p -Name "LabBoostManaged" -Force -ErrorAction SilentlyContinue
                $leftProps = @((Get-ItemProperty -Path $p -ErrorAction SilentlyContinue).PSObject.Properties |
                    Where-Object { $_.Name -notin @("PSPath", "PSParentPath", "PSChildName", "PSDrive", "PSProvider") })
                $leftSubs = @(Get-ChildItem -Path $p -ErrorAction SilentlyContinue)
                if ($leftProps.Count -eq 0 -and $leftSubs.Count -eq 0) {
                    Remove-Item -Path $p -Force -ErrorAction SilentlyContinue
                }
                $removed++
            } catch {}
        }
    }

    Write-LabLog "已无痕解除 $removed 项 LabBoost 注入的 IFEO 流氓免疫护盾（原系统其他项完好无损）" "OK"
    return $removed
}

function Show-BloatwareAppTable {
    param(
        $DisplayList,
        [string]$Title,
        [string]$FilterKeyword = ""
    )
    Write-Host ""
    if (-not [string]::IsNullOrWhiteSpace($FilterKeyword)) {
        Write-Host "  $Title  [当前过滤关键词: $FilterKeyword]" -ForegroundColor Cyan
    } else {
        Write-Host "  $Title" -ForegroundColor Cyan
    }
    Write-Host ("    " + (Format-DisplayPadRight "编号" 6) + (Format-DisplayPadRight "风险等级" 12) + (Format-DisplayPadRight "安装日期" 12) + (Format-DisplayPadRight "大小预估" 10) + (Format-DisplayPadRight "软件名称" 26) + "分类 / 说明") -ForegroundColor DarkGray
    Write-Host "    ──────────────────────────────────────────────────────────────────────────────────────────" -ForegroundColor DarkGray

    $shown = 0
    for ($i = 0; $i -lt $DisplayList.Count; $i++) {
        $app = $DisplayList[$i]
        $num = $i + 1
        if (-not [string]::IsNullOrWhiteSpace($FilterKeyword)) {
            $matchText = "$($app.Name) $($app.Category) $($app.Publisher)"
            if ($matchText -notmatch [regex]::Escape($FilterKeyword)) { continue }
        }
        $shown++
        $tag = switch ($app.Level) {
            "HIGH"   { "[ERR]高危流氓" }
            "MEDIUM" { "[WARN]疑似换皮" }
            default  { "[SKIP]普通三方" }
        }
        $tagColor = switch ($app.Level) {
            "HIGH"   { "Red" }
            "MEDIUM" { "Yellow" }
            default  { "DarkGray" }
        }
        $nameDisplay = if ($app.Name.Length -gt 22) { $app.Name.Substring(0, 21) + "…" } else { $app.Name }
        Write-Host ("    " + (Format-DisplayPadRight "[$num]" 6)) -ForegroundColor White -NoNewline
        Write-Host (Format-DisplayPadRight $tag 12) -ForegroundColor $tagColor -NoNewline
        Write-Host (Format-DisplayPadRight $app.InstallDateDisplay 12) -ForegroundColor DarkCyan -NoNewline
        Write-Host (Format-DisplayPadRight $app.SizeDisplay 10) -ForegroundColor Gray -NoNewline
        Write-Host (Format-DisplayPadRight $nameDisplay 26) -ForegroundColor White -NoNewline
        Write-Host $app.Category -ForegroundColor Gray
    }
    if ($shown -eq 0) {
        Write-Host "    (当前过滤条件下无匹配软件)" -ForegroundColor DarkGray
    }
}


function Get-BloatwareResidualItems {
    param($Report, [bool]$IncludeMedium = $false, [string[]]$SelectedNames = @())
    $items = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($app in @($Report.Apps)) {
        if ($SelectedNames.Count -gt 0 -and $app.Name -notin $SelectedNames) { continue }
        if ($app.Level -eq "MEDIUM" -and -not $IncludeMedium -and $SelectedNames.Count -eq 0) {
            $items.Add([PSCustomObject]@{ Type = "疑似软件"; Name = $app.Name; Reason = "安全模式默认不自动删除 MEDIUM 项，需确认后清理"; Detail = $app.Category })
        } else {
            $items.Add([PSCustomObject]@{ Type = "软件"; Name = $app.Name; Reason = "复查仍存在，可能受驱动保护、权限不足、文件占用或需手动确认"; Detail = "$($app.Level) $($app.Category) $($app.InstallLocation)" })
        }
    }
    foreach ($x in @($Report.Services)) { $items.Add([PSCustomObject]@{ Type = "服务"; Name = $x.Name; Reason = "服务复查仍存在或未禁用"; Detail = "$($x.State)/$($x.StartMode) $($x.PathName)" }) }
    foreach ($x in @($Report.Tasks)) { $items.Add([PSCustomObject]@{ Type = "计划任务"; Name = "$($x.TaskPath)$($x.TaskName)"; Reason = "计划任务复查仍存在"; Detail = $x.Action }) }
    foreach ($x in @($Report.Startups)) { $items.Add([PSCustomObject]@{ Type = "自启动"; Name = $x.Name; Reason = "自启动复查仍存在"; Detail = "$($x.Location) $($x.Command)" }) }
    foreach ($x in @($Report.Processes)) { $items.Add([PSCustomObject]@{ Type = "进程"; Name = "$($x.Name) (PID=$($x.Id))"; Reason = "进程复查仍在运行，可能受驱动保护"; Detail = $x.Path }) }
    foreach ($x in @($Report.WildFolders)) { $items.Add([PSCustomObject]@{ Type = "野生目录"; Name = $x.FullPath; Reason = "目录复查仍存在，可能被占用或权限不足"; Detail = "$($x.SizeMB) MB" }) }
    foreach ($x in @($Report.Shortcuts)) { $items.Add([PSCustomObject]@{ Type = "快捷方式"; Name = $x.Name; Reason = "快捷方式复查仍存在"; Detail = $x.FullPath }) }
    foreach ($x in @($Report.HijackedBrowsers)) { $items.Add([PSCustomObject]@{ Type = "浏览器劫持"; Name = $x.Name; Reason = "快捷方式参数复查仍被篡改"; Detail = "$($x.FullPath) $($x.Arguments)" }) }
    foreach ($x in @($Report.BrowserPolicies)) { $items.Add([PSCustomObject]@{ Type = "浏览器策略"; Name = "$($x.Browser) $($x.Name)"; Reason = "策略复查仍存在，可能权限不足"; Detail = "$($x.RegPath) = $($x.Value)" }) }
    foreach ($x in @($Report.ComMenus)) { $items.Add([PSCustomObject]@{ Type = "COM右键"; Name = $x.Name; Reason = "COM 右键注入复查仍存在"; Detail = "$($x.RegPath) $($x.DllPath)" }) }
    foreach ($err in @($Report.ScanErrors)) { $items.Add([PSCustomObject]@{ Type = "扫描错误"; Name = "审计扫描"; Reason = $err; Detail = "" }) }
    return ,$items
}

function Invoke-BloatwareCleanPass {
    param($Config, $Report, $AppsToRemove, [bool]$RunEnvironmentClean, [bool]$RunSoftDebloat, [bool]$RunIfeo, [ref]$NeedsExplorerRestartRef, [bool]$ConfirmHighRisk = $false)
    $verified = 0
    $timeoutSec = 90
    if ($Config.settings.bloatwareUninstallTimeoutSec) { $timeoutSec = [int]$Config.settings.bloatwareUninstallTimeoutSec }
    if ($RunEnvironmentClean) {
        foreach ($sv in @($Report.Services)) {
            try {
                Stop-Service -Name $sv.Name -Force -ErrorAction SilentlyContinue
                & sc.exe config $sv.Name start= disabled 2>$null | Out-Null
                $configCode = $LASTEXITCODE
                if (Test-IsAdministrator) { & sc.exe delete $sv.Name 2>$null | Out-Null }
                Start-Sleep -Milliseconds 300
                $left = Get-Service -Name $sv.Name -ErrorAction SilentlyContinue
                if (-not $left -or ($left.Status -eq "Stopped" -and $left.StartType -eq "Disabled")) {
                    $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name "服务 $($sv.Name)" -Status "Success" -Reason "已删除或停用并禁用，复查通过")
                } else {
                    [void](Add-LabItemResult -Category "流氓清理" -Name "服务 $($sv.Name)" -Status "Residual" -Reason "sc config 退出码 $configCode，服务仍为 $($left.Status)/$($left.StartType)，可能受驱动保护")
                }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "服务 $($sv.Name)" -Status "Failed" -Reason $_.Exception.Message) }
        }
        foreach ($task in @($Report.Tasks)) {
            try {
                Unregister-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName -Confirm:$false -ErrorAction Stop
                if (-not (Get-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName -ErrorAction SilentlyContinue)) {
                    $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name "计划任务 $($task.TaskName)" -Status "Success" -Reason "已删除并复查不存在")
                }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "计划任务 $($task.TaskName)" -Status "Residual" -Reason $_.Exception.Message) }
        }
        foreach ($startup in @($Report.Startups)) {
            try {
                if ($startup.Type -eq "Registry") { Remove-ItemProperty -Path $startup.Location -Name $startup.Name -Force -ErrorAction Stop }
                else { Remove-Item -LiteralPath $startup.Location -Force -ErrorAction Stop }
                $left = if ($startup.Type -eq "Registry") {
                    $obj = Get-ItemProperty -Path $startup.Location -ErrorAction SilentlyContinue
                    $obj -and $obj.PSObject.Properties[$startup.Name]
                } else { Test-Path -LiteralPath $startup.Location }
                if (-not $left) { $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name "自启动 $($startup.Name)" -Status "Success" -Reason "已删除并复查不存在") }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "自启动 $($startup.Name)" -Status "Residual" -Reason $_.Exception.Message) }
        }
        foreach ($proc in @($Report.Processes)) {
            try {
                & taskkill.exe /F /T /PID $proc.Id 2>$null | Out-Null
                Start-Sleep -Milliseconds 200
                if (-not (Get-Process -Id $proc.Id -ErrorAction SilentlyContinue)) {
                    $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name "进程 $($proc.Name)" -Status "Success" -Reason "已终止并复查不存在")
                } else {
                    [void](Add-LabItemResult -Category "流氓清理" -Name "进程 $($proc.Name)" -Status "Residual" -Reason "进程仍在运行，可能受驱动保护或权限不足")
                }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "进程 $($proc.Name)" -Status "Failed" -Reason $_.Exception.Message) }
        }
    }
    foreach ($app in @($AppsToRemove)) {
        try {
            $result = Remove-SingleBloatwareAppDeep -App $app -NeedsExplorerRestartRef $NeedsExplorerRestartRef -TimeoutSec $timeoutSec
            if ($result.Success) {
                $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name $app.Name -Status "Success" -Reason $result.Reason)
            } else {
                [void](Add-LabItemResult -Category "流氓清理" -Name $app.Name -Status "Residual" -Reason $result.Reason)
            }
        } catch {
            [void](Add-LabItemResult -Category "流氓清理" -Name $app.Name -Status "Failed" -Reason "清理异常，后续项目继续：$($_.Exception.Message)")
        }
    }
    if ($RunEnvironmentClean) {
        foreach ($folder in @($Report.WildFolders)) {
            try {
                if (Test-Path $folder.FullPath) {
                    # 先过删除范围校验再杀进程：校验不过的目录连进程都不动。
                    $wildCheck = Test-LabSafeDeleteDirectory -TargetDir $folder.FullPath -OwnerName ([string]$folder.Name)
                    if (-not $wildCheck.Allowed) {
                        Write-LabLog "野生目录未通过删除校验，跳过杀进程与删除：$($wildCheck.Reason)" "WARN"
                        [void](Add-LabItemResult -Category "流氓清理" -Name "野生目录 $($folder.FullPath)" -Status "Residual" -Reason $wildCheck.Reason)
                        continue
                    }
                    [void](Stop-ProcessesInDirectory -InstallDir $folder.FullPath)
                    $usedTrash = $false
                    $freed = Remove-DirectoryForceWithTrash -TargetDir $folder.FullPath -UsedTrashRef ([ref]$usedTrash) -OwnerName ([string]$folder.Name)
                    if ($usedTrash) { $NeedsExplorerRestartRef.Value = $true }
                    if ($freed -gt 0) { $script:LabStats.DiskFreedMB += [math]::Round($freed / 1MB, 2) }
                }
                if (-not (Test-Path $folder.FullPath)) {
                    $verified++; [void](Add-LabItemResult -Category "流氓清理" -Name "野生目录 $($folder.FullPath)" -Status "Success" -Reason "已删除并复查不存在")
                } else {
                    [void](Add-LabItemResult -Category "流氓清理" -Name "野生目录 $($folder.FullPath)" -Status "Residual" -Reason "目录仍存在，可能被占用、权限不足或需重启")
                }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "野生目录 $($folder.FullPath)" -Status "Failed" -Reason $_.Exception.Message) }
        }
        foreach ($shortcut in @($Report.Shortcuts)) {
            try {
                Remove-Item -LiteralPath $shortcut.FullPath -Force -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $shortcut.FullPath)) { $verified++ }
            } catch { [void](Add-LabItemResult -Category "流氓清理" -Name "快捷方式 $($shortcut.Name)" -Status "Residual" -Reason $_.Exception.Message) }
        }
        $verified += Repair-HijackedBrowserShortcuts -HijackedList $Report.HijackedBrowsers
        $verified += Repair-BrowserPolicyHijack -PolicyList $Report.BrowserPolicies -ConfirmHighRisk:$ConfirmHighRisk
        $comCleaned = $false
        $verified += Clear-BloatwareContextMenuEntries -Config $Config -ComCleanedRef ([ref]$comCleaned)
        if ($comCleaned) { $NeedsExplorerRestartRef.Value = $true }
    }
    if ($RunSoftDebloat) { $verified += Invoke-SoftDebloatKeepApps }
    if ($RunIfeo) { [void](Enable-BloatwareIfeoShield -Config $Config) }
    return $verified
}

function Invoke-BloatwarePurge {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [switch]$AutoConfirm,
        [switch]$ScanOnly,
        [switch]$IncludeMedium,
        [switch]$DryRun,
        [switch]$ConfirmHighRisk,
        [switch]$EnvironmentClean
    )
    Write-LabLog "流氓软件清理：先扫描、按风险分级、多轮清理后复查残留" "STEP"
    $report = Get-BloatwareAuditReport -Config $Config
    $allIndexedApps = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($a in @($report.Apps)) { $allIndexedApps.Add($a) }
    foreach ($o in @($report.OtherApps | Sort-Object Name)) { $allIndexedApps.Add($o) }
    $displayList = if ($AutoConfirm) { $report.Apps } else { $allIndexedApps }
    if (@($displayList).Count -gt 0) {
        Show-BloatwareAppTable -DisplayList $displayList -Title $(if ($AutoConfirm) { "[自动清理范围：默认仅 HIGH，MEDIUM 需确认]" } else { "[第三方软件清单，白名单已隐藏]" })
    }
    foreach ($err in @($report.ScanErrors)) { Write-LabLog "扫描警告：$err" "WARN" }
    Write-LabLog "扫描结果：风险项目 $($report.TotalRiskCount) 处；服务 $(@($report.Services).Count)，任务 $(@($report.Tasks).Count)，自启 $(@($report.Startups).Count)，进程 $(@($report.Processes).Count)，野生目录 $(@($report.WildFolders).Count)" "INFO"

    $allowMedium = $IncludeMedium -or [bool]$Config.settings.allowAutoPurgeMedium
    if ($ScanOnly -or $DryRun -or $script:LabDryRun) {
        $residuals = Get-BloatwareResidualItems -Report $report -IncludeMedium $allowMedium
        $script:LabStats.ResidualItems = $residuals
        $script:LabStats.BloatwareResidualCount = $residuals.Count
        foreach ($item in $residuals) {
            [void](Add-LabItemResult -Category "流氓清理只检查" -Name "$($item.Type) $($item.Name)" -Status "Residual" -Reason $item.Reason -Detail $item.Detail)
        }
        $status = if ($residuals.Count -eq 0) { "Success" } else { "Partial" }
        return [PSCustomObject]@{ Status = $status; Reason = "只检查完成，发现 $($residuals.Count) 项，未执行删除" }
    }

    $selectedNames = [System.Collections.Generic.List[string]]::new()
    # H4: 环境清理/温和去弹窗不再无条件执行。自动模式仅当确有选中目标（或显式
    # -EnvironmentClean）时才跑关联残留清理；无 HIGH 命中整段跳过。
    # 交互编号点名只删点名软件，不连带环境清理；A/M/ALL 是明确选择才包含。
    $runEnvironmentClean = [bool]$EnvironmentClean
    $runSoftDebloat = $false
    $confirmHighRiskEffective = [bool]$ConfirmHighRisk
    $runIfeo = [bool]$Config.settings.enableIfeoShieldInPipeline
    if ($script:LabSafeMode) { $runEnvironmentClean = $false; $runIfeo = $false }
    if ($AutoConfirm) {
        foreach ($app in @($report.Apps | Where-Object { $_.Level -eq "HIGH" -or ($allowMedium -and $_.Level -eq "MEDIUM") })) { $selectedNames.Add($app.Name) }
        if ($selectedNames.Count -gt 0 -or $EnvironmentClean) {
            if (-not $script:LabSafeMode) { $runEnvironmentClean = $true; $runSoftDebloat = $true }
        } else {
            Write-LabLog "无 HIGH 命中且未显式 -EnvironmentClean：跳过环境残留清理与温和去弹窗" "INFO"
            [void](Add-LabItemResult -Category "流氓清理" -Name "环境残留清理" -Status "Skipped" -Reason "无选中清理目标，环境清理与选择绑定，未无条件执行")
        }
        foreach ($app in @($report.Apps | Where-Object { $_.Level -eq "MEDIUM" -and -not $allowMedium })) {
            [void](Add-LabItemResult -Category "流氓清理" -Name $app.Name -Status "Skipped" -Reason "MEDIUM 疑似项，安全模式默认不自动删除；确认后用 -IncludeMedium 或交互清理")
        }
    } else {
        while ($true) {
            Write-Host ""
            Write-Host "  [A] 清理 HIGH + 环境残留 + 温和去弹窗（克制默认）" -ForegroundColor Green
            Write-Host "  [M] 清理 HIGH + MEDIUM + 环境残留（需确认）" -ForegroundColor Yellow
            Write-Host "  [编号] 点名清理，如 1,3,5-8" -ForegroundColor Yellow
            Write-Host "  [P] 仅温和去弹窗 + IFEO 护盾；[U] 解除 IFEO；[ALL] 全部第三方（YES 确认）；[N] 取消" -ForegroundColor Gray
            $ans = Read-Host "  请输入清理指令 [默认 A]"
            if ([string]::IsNullOrWhiteSpace($ans)) { $ans = "A" }
            $ansUp = $ans.Trim().ToUpperInvariant()
            if ($ansUp -in @("N", "0", "Q")) {
                [void](Add-LabItemResult -Category "流氓清理" -Name "用户选择" -Status "Skipped" -Reason "用户取消")
                return [PSCustomObject]@{ Status = "Skipped"; Reason = "用户取消清理" }
            } elseif ($ansUp -eq "P") {
                $count = Invoke-SoftDebloatKeepApps
                $ifeo = Enable-BloatwareIfeoShield -Config $Config
                return [PSCustomObject]@{ Status = "Success"; Reason = "温和去弹窗 $count 项，IFEO $ifeo 项" }
            } elseif ($ansUp -eq "U") {
                [void](Disable-BloatwareIfeoShield)
                return [PSCustomObject]@{ Status = "Success"; Reason = "已解除 LabBoost IFEO 护盾" }
            } elseif ($ansUp -eq "A") {
                foreach ($app in @($report.Apps | Where-Object { $_.Level -eq "HIGH" })) { $selectedNames.Add($app.Name) }
                $runEnvironmentClean = -not $script:LabSafeMode; $runSoftDebloat = $true; $confirmHighRiskEffective = $true
                break
            } elseif ($ansUp -eq "M") {
                $confirm = Read-Host "  确认同时清理 MEDIUM 疑似项？输入 Y 确认"
                if ($confirm -notmatch '^[Yy]') { continue }
                $allowMedium = $true
                foreach ($app in @($report.Apps)) { $selectedNames.Add($app.Name) }
                $runEnvironmentClean = -not $script:LabSafeMode; $runSoftDebloat = $true; $confirmHighRiskEffective = $true
                break
            } elseif ($ansUp -eq "ALL") {
                $confirm = Read-Host "  确认卸载清单全部 $($allIndexedApps.Count) 个第三方软件？输入 YES 确认"
                if ($confirm -ne "YES") { continue }
                $allowMedium = $true
                foreach ($app in $allIndexedApps) { $selectedNames.Add($app.Name) }
                $runEnvironmentClean = -not $script:LabSafeMode; $runSoftDebloat = $true; $confirmHighRiskEffective = $true
                break
            } else {
                $indices = Parse-SelectionIndices -InputText $ans.Trim() -MaxIndex $allIndexedApps.Count
                if ($indices.Count -eq 0) { Write-LabLog "未识别指令或编号" "WARN"; continue }
                $allowMedium = $true
                foreach ($idx in $indices) { $selectedNames.Add($allIndexedApps[$idx - 1].Name) }
                Write-LabLog "编号点名模式：只清理点名软件，不连带环境残留清理/去弹窗" "INFO"
                break
            }
        }
    }

    $rounds = 3
    if ($Config.settings.bloatwareCleanupRounds) { $rounds = [math]::Max(1, [math]::Min(5, [int]$Config.settings.bloatwareCleanupRounds)) }
    $totalVerified = 0
    $needsExplorerRestart = $false
    $currentReport = $report
    $residuals = $null
    for ($round = 1; $round -le $rounds; $round++) {
        $appsToRemove = @(@($currentReport.Apps) + @($currentReport.OtherApps) | Where-Object { $_.Name -in $selectedNames })
        Write-LabLog "流氓清理第 $round / $rounds 轮：目标软件 $($appsToRemove.Count) 个" "STEP"
        $totalVerified += Invoke-BloatwareCleanPass -Config $Config -Report $currentReport -AppsToRemove $appsToRemove -RunEnvironmentClean $runEnvironmentClean -RunSoftDebloat ($runSoftDebloat -and $round -eq 1) -RunIfeo ($runIfeo -and $round -eq 1) -NeedsExplorerRestartRef ([ref]$needsExplorerRestart) -ConfirmHighRisk $confirmHighRiskEffective
        $currentReport = Get-BloatwareAuditReport -Config $Config
        $residuals = Get-BloatwareResidualItems -Report $currentReport -IncludeMedium $allowMedium -SelectedNames $selectedNames.ToArray()
        if (-not $runEnvironmentClean) {
            $envTypes = @("服务","计划任务","自启动","进程","野生目录","快捷方式","浏览器劫持","浏览器策略","COM右键")
            $keptResiduals = [System.Collections.Generic.List[PSCustomObject]]::new()
            foreach ($residual in $residuals) { if ($residual.Type -notin $envTypes) { $keptResiduals.Add($residual) } }
            $residuals = $keptResiduals
        }
        # 未选中的 MEDIUM 在自动模式下属于跳过，不计为清理失败残留。
        if ($AutoConfirm -and -not $allowMedium) {
            $filteredResiduals = [System.Collections.Generic.List[PSCustomObject]]::new()
            foreach ($residual in $residuals) { if ($residual.Type -ne "疑似软件") { $filteredResiduals.Add($residual) } }
            $residuals = $filteredResiduals
        }
        Write-LabLog "第 $round 轮复查：残留 $($residuals.Count) 项" $(if ($residuals.Count -eq 0) { "OK" } else { "WARN" })
        if ($residuals.Count -eq 0) { break }
        if ($round -lt $rounds) { Start-Sleep -Seconds 2 }
    }
    if (Test-Path "C:\Program Files\7-Zip\7zFM.exe") {
        try { Repair-ArchiveFileAssociations } catch { Write-LabLog "压缩包关联修复失败：$($_.Exception.Message)" "WARN" }
    }
    if ($needsExplorerRestart) {
        try {
            Stop-Process -Name "explorer" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 1200
            if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) { Start-Process "explorer.exe" }
        } catch { Write-LabLog "重启资源管理器失败：$($_.Exception.Message)" "WARN" }
    }
    $script:LabStats.BloatwarePurgedCount = $totalVerified
    $script:LabStats.ResidualItems = $residuals
    $script:LabStats.BloatwareResidualCount = $residuals.Count
    foreach ($item in $residuals) {
        [void](Add-LabItemResult -Category "流氓清理残留" -Name "$($item.Type) $($item.Name)" -Status "Residual" -Reason $item.Reason -Detail $item.Detail)
    }
    $status = if ($residuals.Count -eq 0) { "Success" } else { "Partial" }
    $reason = "多轮清理验证成功 $totalVerified 项，残留 $($residuals.Count) 项"
    Write-LabLog "流氓清理完成：$reason" $(if ($residuals.Count -eq 0) { "OK" } else { "WARN" })
    if ($selectedNames | Where-Object { $_ -match '360|2345' }) {
        Write-LabLog "提示：360/2345 若开启驱动保护，可能需要手动点确认或重启后再次运行清理。" "INFO"
    }
    return [PSCustomObject]@{ Status = $status; Reason = $reason; VerifiedCount = $totalVerified; ResidualCount = $residuals.Count }
}

# 快速方案仅处理指定产品的机器级静默卸载项，不按宽泛厂商或目录名删除。
function Test-LabQuickTarget {
    param($Item,$Rules)
    if ($Item.SystemComponent -or $Item.NoRemove -or -not $Item.Publisher) { return $false }
    $risk = Get-SoftwareRiskAssessment -Name $Item.DisplayName -Publisher $Item.Publisher -Rules $Rules -InstallLocation $Item.InstallLocation
    if ($risk.Level -ne "HIGH") { return $false }
    $products = @(
        @{ name="2345好压|HaoZip|2345看图王|2345加速浏览器"; vendor="2345|二三四五" }
        @{ name="快压|KuaiZip"; vendor="KuaiZip|快压|上海广乐" }
        @{ name="小鸟壁纸|BirdWallpaper"; vendor="小鸟壁纸|BirdWallpaper|鲁大师|大师科技" }
        @{ name="360压缩|360Zip|360壁纸|360画报|360桌面|360Desktop|360软件管家|360安全浏览器|360极速浏览器|360极速浏览器X"; vendor="360|奇虎|Qihoo" }
    )
    foreach ($product in $products) {
        if ($Item.DisplayName -match ("^(?:" + $product.name + ")(?:\s+[vV]?\d+(?:\.\d+)*)?$") -and $Item.Publisher -match $product.vendor) { return $true }
    }
    return $false
}

function Get-LabQuietRemoval {
    param($Item)
    $guid = [string]$Item.PSChildName
    if ($Item.WindowsInstaller -eq 1 -and $guid -match '^\{[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\}$') {
        return @{ file=(Join-Path $env:SystemRoot "System32\msiexec.exe"); params=@("/x",$guid,"/qn","/norestart") }
    }
    $line = ([string]$Item.QuietUninstallString).Trim()
    if ($line -notmatch '^"([^"]+\\(?:unins\d*|uninstall|uninst)\.exe)"\s+((?:/(?:s|silent|verysilent|norestart|suppressmsgboxes)\s*)+)$') { return }
    $exe = $Matches[1]
    $flags = $Matches[2].Trim() -split '\s+'
    if (-not ($flags -match '^/(s|silent|verysilent)$')) { return }
    if (-not $Item.InstallLocation -or $exe -notmatch '^[A-Za-z]:\\' -or $exe -match '\\\.\.?\\') { return }
    if (-not (Test-LabPathUnderRoot -Path $exe -Root $Item.InstallLocation)) { return }
    $roots = @($env:ProgramFiles,[Environment]::GetEnvironmentVariable("ProgramFiles(x86)"))
    if (-not @($roots | Where-Object { $_ -and (Test-LabPathUnderRoot -Path $exe -Root $_) }).Count) { return }
    $sig = Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction Stop
    if ($sig.Status -ne "Valid" -or $sig.SignerCertificate.GetNameInfo("SimpleName",$false) -ne $Item.Publisher) { return }
    return @{ file=$exe; params=$flags }
}

# 预览和执行用同一身份。名称、发布者、卸载参数等变化后，旧选择不再生效。
function Get-LabRemovalKey {
    param($Item)
    $identity = @($Item.PSPath,$Item.DisplayName,$Item.DisplayVersion,$Item.Publisher,
        $Item.InstallLocation,$Item.WindowsInstaller,$Item.QuietUninstallString) -join [char]0
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity)))).Replace("-","").Substring(0,32) }
    finally { $sha.Dispose() }
}

function ConvertTo-LabProductName {
    param([string]$Text)
    # 全角数字、零宽字符和品牌间空格只用于发现，绝不能扩大静默卸载范围。
    try { $Text = $Text.Normalize([Text.NormalizationForm]::FormKC) } catch {}
    return ($Text -replace '[\p{Cf}\s]','')
}

function Get-LabBundleSignal {
    param([string]$Text)
    $value=ConvertTo-LabProductName $Text
    if ($value -match '360(安全卫士|杀毒|企业安全|终端安全|TotalSecurity)') { return "防护软件，需通过系统卸载入口处理" }
    if ($value -match '360(画报|壁纸|压缩|桌面|软件管家|驱动大师|安全浏览器|极速浏览器|Zip|Huabao|Wallpaper|Desktop|Chrome|se6)') { return "360 系列" }
    if ($value -match '2345(看图王|加速浏览器|好压|Explorer|Pic|MiniPage)|HaoZip|KuaiZip|快压|小鸟壁纸|BirdWallpaper|飞火壁纸|元气壁纸|今日热点|MiniNews') { return "已知产品特征" }
    return ""
}

function Get-LabRunClues {
    foreach ($scope in @("HKLM","HKCU")) {
        $path=$scope + ":\Software\Microsoft\Windows\CurrentVersion\Run"
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $key=Get-Item -LiteralPath $path -ErrorAction Stop
        try {
            foreach ($name in $key.GetValueNames()) {
                if (-not $name) { continue }
                $value=$key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($value -isnot [string]) { continue }
                $signal=Get-LabBundleSignal "$name $value"
                if (-not $signal) { continue }
                @{ path=$path; name=$name; value=$value; signal=$signal; scope=$scope }
            }
        } finally { $key.Dispose() }
    }
}

function Get-LabBundleClues {
    foreach ($run in Get-LabRunClues) {
        @{ name=$run.name; publisher=("启动项 · "+$run.scope); eligible=$false
           reason=($run.signal+"，仅作为复查线索") }
    }
    $roots=@($env:ProgramFiles,[Environment]::GetEnvironmentVariable("ProgramFiles(x86)"),$env:LOCALAPPDATA,$env:APPDATA,$env:ProgramData)
    foreach ($root in @($roots | Where-Object { $_ } | Select-Object -Unique)) {
        foreach ($folder in @("360\360zip","360\360se6","360\360Chrome","360\360Wallpaper","360\360Huabao","360\360Desktop","2345Soft\HaoZip","2345Soft\2345Pic","2345Soft\2345Explorer","KuaiZip","BirdWallpaper","HaoZip","MiniNews")) {
            $path=Join-Path $root $folder
            if (Test-Path -LiteralPath $path -PathType Container) {
                @{ name=$folder; publisher=("目录 · "+(Split-Path -Leaf $root)); eligible=$false
                   reason="目录仍存在，可能包含个人数据，保留" }
            }
        }
    }
}

function Test-LabOrphanCandidate {
    param($Run,$Item)
    if (-not $Item.InstallLocation -or $Run.signal -like "防护*") { return $false }
    if ($Run.value -notmatch '^"([A-Za-z]:\\[^"]+\.exe)"(?:\s|$)') { return $false }
    $exe=$Matches[1]
    if ($exe -match '\\\.\.?\\' -or $exe.Substring(2).Contains(":")) { return $false }
    $leaf=[IO.Path]::GetFileName($exe)
    if ($leaf -notmatch '^(360Zip|360Wallpaper|360Huabao|360Desktop|HaoZip|KuaiZip|BirdWallpaper)\.exe$') { return $false }
    if (-not (Test-LabPathUnderRoot $exe $Item.InstallLocation)) { return $false }
    foreach ($root in @($env:ProgramFiles,[Environment]::GetEnvironmentVariable("ProgramFiles(x86)"))) {
        if ($root -and (Test-LabPathUnderRoot $Item.InstallLocation $root) -and
            ([IO.Path]::GetFullPath($Item.InstallLocation).TrimEnd('\') -ne [IO.Path]::GetFullPath($root).TrimEnd('\'))) { return $true }
    }
    return $false
}

function Remove-LabEmptyBundleFolder {
    param($Item)
    if (-not $Item.InstallLocation) { return }
    $folder=([string]$Item.InstallLocation).TrimEnd('\')
    if ($folder -notmatch '^[A-Za-z]:\\' -or $folder -match '\\\.\.?\\') { return }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return }
    foreach ($root in @($env:ProgramFiles,[Environment]::GetEnvironmentVariable("ProgramFiles(x86)"))) {
        if (-not $root -or -not (Test-LabPathUnderRoot $folder $root)) { continue }
        $relative=$folder.Substring($root.TrimEnd('\').Length).TrimStart('\')
        if ($relative -notmatch '^(360\\(360Zip|360Wallpaper|360Huabao|360Desktop)|2345Soft\\(HaoZip|2345Pic)|KuaiZip|HaoZip|BirdWallpaper)$') { return }
        if ((Test-LabReparsePoint $folder) -or (Test-LabReparsePoint (Split-Path -Parent $folder))) { return }
        if (@(Get-ChildItem -LiteralPath $folder -Force -ErrorAction Stop | Select-Object -First 1).Count) { return }
        [IO.Directory]::Delete($folder,$false)
        Write-LabLog "已移除空安装目录 $relative" "OK"
        return
    }
}

function Remove-LabVerifiedOrphans {
    param($Before,$Item)
    foreach ($run in $Before) {
        if (-not (Test-LabOrphanCandidate $run $Item)) { continue }
        $file=($run.value -split '"')[1]
        if (Test-Path -LiteralPath $file -ErrorAction Stop) { continue }
        if (-not (Test-Path -LiteralPath $run.path)) { continue }
        $key=Get-Item -LiteralPath $run.path -ErrorAction Stop
        try {
            $now=$key.GetValue($run.name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($now -cne $run.value) { continue }
        } finally { $key.Dispose() }
        if ($run.name -match '[*?\[\]]') { continue }
        Remove-ItemProperty -LiteralPath $run.path -Name $run.name -ErrorAction Stop
        $key=Get-Item -LiteralPath $run.path -ErrorAction Stop
        try {
            if ($key.GetValueNames() -contains $run.name) { throw "失效启动项仍存在" }
        } finally { $key.Dispose() }
        Write-LabLog "已清除该产品失效的启动项 $($run.name)" "OK"
    }
}

function Get-LabRemovalPreview {
    param($Config)
    foreach ($scope in @("HKLM","HKCU")) {
        foreach ($prefix in @("SOFTWARE","SOFTWARE\WOW6432Node")) {
            $root = $scope + ":\" + $prefix + "\Microsoft\Windows\CurrentVersion\Uninstall"
            if (-not (Test-Path -LiteralPath $root)) { continue }
            foreach ($item in Get-ItemProperty -Path "$root\*" -ErrorAction Stop) {
                if ($item.SystemComponent -or -not $item.DisplayName) { continue }
                $risk = Get-SoftwareRiskAssessment -Name $item.DisplayName -Publisher $item.Publisher -Rules $Config.bloatwareRules -InstallLocation $item.InstallLocation
                if ($risk.Level -eq "PROTECTED") { continue }
                $signal = Get-LabBundleSignal "$($item.DisplayName) $($item.InstallLocation)"
                if ($risk.Level -notin @("HIGH","MEDIUM") -and -not $signal) { continue }
                $eligible = $scope -eq "HKLM" -and (Test-LabQuickTarget $item $Config.bloatwareRules)
                $reason = if ($signal -like "防护*") { $signal }
                    elseif ($eligible) { "产品与厂商匹配，执行时复核静默卸载方式" }
                    elseif ($scope -eq "HKCU") { "个人安装，仅供检查" }
                    elseif ($risk.Level -eq "MEDIUM") { "仅关键词匹配，不自动处理" }
                    else { "不符合精确产品与厂商规则，仅供检查" }
                @{ id=(Get-LabRemovalKey $item); name=[string]$item.DisplayName
                   publisher=[string]$item.Publisher; eligible=$eligible; reason=$reason }
            }
        }
    }
}

function New-LabRemovalTask {
    param($Body)
    $ids = @($Body.ids)
    if ($Body.confirm -isnot [bool] -or -not $Body.confirm -or $ids.Count -lt 1 -or $ids.Count -gt 64) { throw "请确认选择 1 到 64 个项目" }
    foreach ($id in $ids) {
        if ($id -isnot [string] -or $id -cnotmatch '\A[A-F0-9]{32}\z') { throw "无效的清理编号" }
    }
    $keys = @($ids | Select-Object -Unique)
    return @{ label="清理选中的 $($keys.Count) 项"; args=@("-DesktopPlan","clean","-RemovalKeys",($keys -join "_"),"-Yes") }
}

function Invoke-LabQuickRemoval {
    param($Config,[string]$RootDir,[string]$RemovalKeys="")
    $ErrorActionPreference = "Stop"
    if ($script:LabDryRun -or $script:LabSafeMode -or -not (Test-IsAdministrator)) { throw "自动卸载需要管理员权限且不在只读或安全模式" }
    $backup = New-LabPreRunBackup -Config $Config -RootDir $RootDir -CreateRestorePoint:([bool]$Config.settings.createRestorePoint)
    if ($backup.Status -ne "Success") { throw "备份未成功，已跳过全部卸载" }
    $beforeRuns = @(Get-LabRunClues)
    $failed = 0
    $removed = 0
    $pending = @{}
    if ($RemovalKeys) { foreach ($id in $RemovalKeys.Split("_")) { $pending[$id]=$true } }
    foreach ($prefix in @("SOFTWARE","SOFTWARE\WOW6432Node")) {
        $root = "HKLM:\$prefix\Microsoft\Windows\CurrentVersion\Uninstall"
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($item in Get-ItemProperty -Path "$root\*") {
            if (-not (Test-LabQuickTarget $item $Config.bloatwareRules)) { continue }
            if ($RemovalKeys) {
                $key=Get-LabRemovalKey $item
                if (-not $pending.ContainsKey($key)) { continue }
                $pending.Remove($key)
            }
            try {
                $spec = Get-LabQuietRemoval $item
                if (-not $spec) { throw "缺少可验证的静默卸载方式，保留原程序" }
                $proc = Start-Process -FilePath $spec.file -ArgumentList $spec.params -PassThru
                if (-not $proc.WaitForExit(120000)) { throw "静默卸载超时，请稍后复查" }
                if ($proc.ExitCode -notin @(0,3010) -or (Test-Path -LiteralPath $item.PSPath)) {
                    throw "卸载项仍在或卸载异常，退出码 $($proc.ExitCode)"
                }
                Write-LabLog "已卸载并复查 $($item.DisplayName)" "OK"
                $removed++
                if ($proc.ExitCode -eq 0) {
                    Remove-LabVerifiedOrphans $beforeRuns $item
                    Remove-LabEmptyBundleFolder $item
                }
                else { Write-LabLog "厂商提示需要重启后完成卸载" "WARN" }
            } catch {
                Write-LabLog "$($item.DisplayName) 未完成。$($_.Exception.Message)" "WARN"
                $failed++
            }
        }
    }
    if ($pending.Count -gt 0) {
        Write-LabLog "有 $($pending.Count) 个项目已变化或消失，未执行，请重新检查" "WARN"
        $failed += $pending.Count
    }
    $left = @(Get-LabRemovalPreview $Config)
    $clues = @(Get-LabBundleClues)
    Write-LabLog "清理后复查，另有登记项 $($left.Count) 个、启动项与目录线索 $($clues.Count) 个，线索不代表仍安装" "INFO"
    foreach ($row in @($left)+@($clues)) { Write-LabLog "保留 $($row.name) · $($row.reason)" "INFO" }
    Write-LabLog "自动清理完成，卸载 $removed 项，未完成 $failed 项" "INFO"
    if ($failed) { throw "部分项目未卸载，详见日志" }
}
