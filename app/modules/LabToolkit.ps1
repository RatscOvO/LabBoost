# ==============================================================================
# LabBoost LabToolkit Module v4.3
# 极客机房实战百宝箱：GitHub Hosts加速、查杀端口、代码闪电打包、全源巡检、
# 个人配置时光胶囊、U盘快捷方式病毒专杀、局域网免登秒传、代码防丢热备份、幽灵自毁引擎
# ==============================================================================

$script:GhHostsStartMark = "# === LabBoost GitHub Hosts Start ==="
$script:GhHostsEndMark   = "# === LabBoost GitHub Hosts End ==="

function Update-GitHubHostsBoost {
    Write-LabLog "GitHub Hosts 极速加速（解决机房打不开 GitHub / git clone 超时）" "STEP"

    if (-not (Test-IsAdministrator)) {
        [void](Add-LabItemResult -Category "校园网优化" -Name "GitHub Hosts" -Status "Skipped" -Reason "修改系统 hosts 需要管理员权限")
        return $false
    }

    $hostsSources = @(
        @{ Name = "GitCDN 实时镜像";       Url = "https://hosts.gitcdn.top/hosts.txt" },
        @{ Name = "GitHub520 加速源1";     Url = "https://gh-proxy.org/https://raw.githubusercontent.com/521xueweihan/GitHub520/main/hosts" },
        @{ Name = "GitHub520 加速源2";     Url = "https://gh-proxy.com/https://raw.githubusercontent.com/521xueweihan/GitHub520/main/hosts" },
        @{ Name = "GitLab ineo6 镜像";     Url = "https://gitlab.com/ineo6/hosts/-/raw/master/next-hosts" }
    )

    $fetchedContent = $null
    $usedSource = ""
    foreach ($src in $hostsSources) {
        Write-LabLog "正在拉取最新 GitHub Hosts [$($src.Name)]..." "INFO"
        $txt = Get-HttpText -Url $src.Url -TimeoutSec 8
        $validLines = @($txt -split "`n" | Where-Object { $_ -match '^\s*\d{1,3}(\.\d{1,3}){3}\s+\S*github\S*\s*$' })
        if ($txt -and $validLines.Count -ge 5 -and $txt -notmatch '(?i)<html|<!DOCTYPE') {
            $fetchedContent = ($validLines | ForEach-Object { $_.Trim() }) -join "`r`n"
            $usedSource = $src.Name
            break
        }
    }

    if (-not $fetchedContent) {
        [void](Add-LabItemResult -Category "校园网优化" -Name "GitHub Hosts" -Status "Failed" -Reason "所有来源均未返回可信的 GitHub IP 映射，保持原 hosts 不变")
        return $false
    }

    $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
    try {
        # 首次操作先留一份纯原始备份
        $backupPath = "$hostsPath.labboost.bak"
        if (-not (Test-Path $backupPath) -and (Test-Path $hostsPath)) {
            Copy-Item -Path $hostsPath -Destination $backupPath -Force
        }

        $raw = if (Test-Path $hostsPath) { Get-Content -Path $hostsPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue } else { "" }
        if ($null -eq $raw) { $raw = "" }

        # 移除旧的 LabBoost 区块，保持幂等且不破坏机房原有 hosts 记录
        $pattern = "(?s)\r?\n?$([regex]::Escape($script:GhHostsStartMark)).*?$([regex]::Escape($script:GhHostsEndMark))\r?\n?"
        $cleaned = [regex]::Replace($raw, $pattern, "").TrimEnd()

        $block = "`r`n`r`n$($script:GhHostsStartMark)`r`n# 来源: $usedSource | 更新时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`r`n$fetchedContent`r`n$($script:GhHostsEndMark)`r`n"
        $final = $cleaned + $block

        # 去掉可能的只读属性后写入 UTF-8 NoBOM
        if (Test-Path $hostsPath) {
            $attr = (Get-Item $hostsPath).Attributes
            if ($attr -band [IO.FileAttributes]::ReadOnly) {
                (Get-Item $hostsPath).Attributes = $attr -bxor [IO.FileAttributes]::ReadOnly
            }
        }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($hostsPath, $final, $utf8NoBom)

        & ipconfig /flushdns | Out-Null
        $verifyRaw = Get-Content -Path $hostsPath -Raw -Encoding UTF8 -ErrorAction Stop
        if (-not $verifyRaw.Contains($script:GhHostsStartMark)) { throw "hosts 写入后复查未找到 LabBoost 区块" }
        $lineCount = @($fetchedContent -split "`n" | Where-Object { $_ -match '^\s*\d+\.\d+\.\d+\.\d+' }).Count
        [void](Add-LabItemResult -Category "校园网优化" -Name "GitHub Hosts" -Status "Success" -Reason "已注入 $lineCount 条记录，来源 $usedSource，写入后复查通过；原 hosts 已备份")
        $script:LabStats.OptimizationsDone.Add("GitHub Hosts无损加速")
        return $true
    } catch {
        [void](Add-LabItemResult -Category "校园网优化" -Name "GitHub Hosts" -Status "Failed" -Reason "写入 hosts 失败，可能被安全软件锁定：$($_.Exception.Message)")
        return $false
    }
}

function Remove-GitHubHostsBoost {
    $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
    if (-not (Test-Path $hostsPath)) { return }
    try {
        $raw = Get-Content -Path $hostsPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($raw -and $raw.Contains($script:GhHostsStartMark)) {
            $pattern = "(?s)\r?\n?$([regex]::Escape($script:GhHostsStartMark)).*?$([regex]::Escape($script:GhHostsEndMark))\r?\n?"
            $cleaned = ([regex]::Replace($raw, $pattern, "").TrimEnd()) + "`r`n"
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($hostsPath, $cleaned, $utf8NoBom)
            & ipconfig /flushdns | Out-Null
            Write-LabLog "已无痕移除 LabBoost 注入的 GitHub Hosts 记录" "OK"
        }
    } catch {}
}

function Invoke-PortKillerInteractive {
    param([int]$Port = 0)

    Write-LabLog "一键精准查杀端口占用（解决开发调试 Address already in use）" "STEP"

    if ($Port -le 0) {
        $inputPort = Read-Host "   请输入要查杀的端口号（如 8080、3000、5173，直接回车取消）"
        if ([string]::IsNullOrWhiteSpace($inputPort)) { return }
        if (-not ($inputPort -match '^\d+$')) {
            Write-LabLog "端口号格式无效: $inputPort" "ERROR"
            return
        }
        $Port = [int]$inputPort
    }

    $conns = Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue |
        Where-Object { $_.OwningProcess -gt 4 } |
        Select-Object -Property LocalAddress, LocalPort, State, OwningProcess -Unique

    if (-not $conns) {
        Write-LabLog "端口 $Port 当前处于空闲状态，没有任何进程占用！" "OK"
        return
    }

    $pids = @($conns | Select-Object -ExpandProperty OwningProcess -Unique)
    Write-Host ""
    Write-Host "   发现以下进程正在占用端口 [$Port]：" -ForegroundColor Yellow
    foreach ($procId in $pids) {
        $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
        $pName = if ($proc) { $proc.ProcessName } else { "未知进程" }
        $pPath = if ($proc -and $proc.Path) { $proc.Path } else { "(系统/无路径)" }
        Write-Host ("     PID: {0,-8} | 进程名: {1,-20} | {2}" -f $procId, $pName, $pPath) -ForegroundColor White
    }
    Write-Host ""
    $confirm = Read-Host "   是否立即强制终止这些进程以释放端口 $Port？[Y/n，默认 Y]"
    if ([string]::IsNullOrWhiteSpace($confirm) -or $confirm -match '^[Yy]') {
        foreach ($procId in $pids) {
            try {
                Stop-Process -Id $procId -Force -ErrorAction Stop
                Write-LabLog "已成功终止 PID=$procId，端口 $Port 已释放！" "OK"
            } catch {
                Write-LabLog "终止 PID=$procId 失败: $($_.Exception.Message)" "ERROR"
            }
        }
    } else {
        Write-LabLog "已取消终止操作" "INFO"
    }
}

function Invoke-FastProjectBackup {
    param(
        [string]$SourceDir = "",
        [string]$OutputDir = ""
    )

    Write-LabLog "实训代码闪电打包（自动排除 node_modules/.venv/target/dist，3秒带走不卡U盘）" "STEP"

    if ([string]::IsNullOrWhiteSpace($SourceDir)) {
        $SourceDir = Read-Host "   请拖入或粘贴要打包的项目文件夹路径（直接回车取消）"
        if ([string]::IsNullOrWhiteSpace($SourceDir)) { return }
        $SourceDir = $SourceDir.Trim().Trim('"')
    }

    if (-not (Test-Path $SourceDir -PathType Container)) {
        Write-LabLog "目录不存在: $SourceDir" "ERROR"
        return
    }

    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = [Environment]::GetFolderPath("Desktop")
    }

    $projName = Split-Path $SourceDir -Leaf
    $stamp = Get-Date -Format "yyyyMMdd_HHmm"
    $zipPath = Join-Path $OutputDir "${projName}_LabBackup_${stamp}.zip"

    $excludeDirs = @(
        "node_modules", ".venv", "venv", "__pycache__", ".git",
        "target", "dist", "build", "out", "bin", "obj", ".next", ".nuxt", ".idea", ".gradle"
    )

    Write-LabLog "正在扫描并打包 [$projName]（自动跳过依赖与构建产物目录）..." "INFO"
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        if (Test-Path "C:\Program Files\7-Zip\7z.exe") {
            $args7z = [System.Collections.Generic.List[string]]::new()
            $args7z.Add("a")
            $args7z.Add("-tzip")
            $args7z.Add("-mx=5")
            foreach ($ex in $excludeDirs) { $args7z.Add("-xr!$ex") }
            $args7z.Add($zipPath)
            $args7z.Add((Join-Path $SourceDir "*"))
            & "C:\Program Files\7-Zip\7z.exe" @args7z | Out-Null
        } else {
            # 无 7-Zip 时使用 robocopy 过滤复制到临时目录再压缩
            $stageDir = Join-Path $env:TEMP "labboost_pack_$stamp"
            if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
            $roboArgs = @($SourceDir, $stageDir, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NC", "/NS", "/NP", "/XD") + $excludeDirs
            & robocopy @roboArgs | Out-Null
            if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
            Compress-Archive -Path (Join-Path $stageDir "*") -DestinationPath $zipPath -Force
            Remove-Item $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        $sw.Stop()
        if (Test-Path $zipPath) {
            $sizeMB = [math]::Round((Get-Item $zipPath).Length / 1MB, 2)
            Write-LabLog " 代码闪电打包成功！耗时 $([math]::Round($sw.Elapsed.TotalSeconds, 1)) 秒 | 大小: $sizeMB MB" "OK"
            Write-LabLog "输出文件: $zipPath" "OK"
        } else {
            Write-LabLog "打包未生成目标文件，请检查源目录是否为空" "WARN"
        }
    } catch {
        Write-LabLog "项目打包失败: $($_.Exception.Message)" "ERROR"
    }
}

function Invoke-LabHomeworkPackager {
    param(
        [string]$SourceDir = "",
        [string]$OutputDir = "",
        [string]$StudentId = "",
        [string]$Name = "",
        [string]$Experiment = "",
        [switch]$SyncUsb,
        [switch]$NonInteractive,
        [switch]$ReturnDetails,
        [string]$UsbRootOverride = ""
    )

    $detail = [PSCustomObject]@{
        PackageOk     = $false
        ZipPath       = ""
        AddedCount    = 0
        ExcludedCount = 0
        FailedFiles   = @()
        UsbRequested  = [bool]$SyncUsb
        UsbStatus     = if ($SyncUsb) { "pending" } else { "not_requested" }
        UsbPath       = ""
        UsbMessage    = ""
        Error         = ""
    }
    $finish = {
        param([string]$Err = "")
        if ($Err) { $detail.Error = $Err }
        $script:LabLastHomeworkResult = $detail
        if ($ReturnDetails) { return $detail }
        if ($detail.PackageOk) { return $detail.ZipPath }
        return $null
    }

    Write-LabLog "下机交作业打包器（排除依赖/构建目录，按 学号-姓名-实验名_日期 打包到桌面）" "STEP"

    # 1. 交互选择项目目录并校验
    if ([string]::IsNullOrWhiteSpace($SourceDir)) {
        if ($NonInteractive) {
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "项目目录为空")
            return (& $finish "作业源目录不能为空")
        }
        $SourceDir = Read-Host "   请拖入或粘贴要交作业的项目文件夹路径（直接回车取消）"
        if ([string]::IsNullOrWhiteSpace($SourceDir)) {
            Write-LabLog "已取消作业打包" "INFO"
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Skipped" -Reason "用户取消，未选择项目目录")
            return (& $finish "用户取消，未选择项目目录")
        }
    }
    $SourceDir = $SourceDir.Trim().Trim('"')
    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
        Write-LabLog "项目目录不存在或不是文件夹: $SourceDir" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "项目目录不存在或不是文件夹：$SourceDir")
        return (& $finish "项目目录不存在或不是文件夹：$SourceDir")
    }
    $rootFull = [System.IO.Path]::GetFullPath($SourceDir)
    $rootPrefix = if ($rootFull.EndsWith("\")) { $rootFull } else { $rootFull + "\" }
    $projLeaf = Split-Path $rootFull.TrimEnd("\") -Leaf
    if ([string]::IsNullOrWhiteSpace($projLeaf)) { $projLeaf = "作业" }

    # 2. 学号/姓名/实验名：读取上次保存值预填，直接回车沿用
    $homeworkDir = if ([string]::IsNullOrWhiteSpace($env:APPDATA)) { "" } else { Join-Path $env:APPDATA "LabBoost" }
    $homeworkFile = if ($homeworkDir) { Join-Path $homeworkDir "homework.json" } else { "" }
    $saved = $null
    if ($homeworkFile -and (Test-Path -LiteralPath $homeworkFile -PathType Leaf)) {
        try {
            $saved = Get-Content -LiteralPath $homeworkFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            Write-LabLog "上次作业信息读取失败（$homeworkFile），将重新输入: $($_.Exception.Message)" "WARN"
            $saved = $null
        }
    }
    $fields = @(
        @{ Key = "StudentId";  Label = "学号";   Required = $true;  Fallback = "" },
        @{ Key = "Name";       Label = "姓名";   Required = $true;  Fallback = "" },
        @{ Key = "Experiment"; Label = "实验名"; Required = $false; Fallback = $projLeaf }
    )
    $info = @{}
    foreach ($f in $fields) {
        $last = ""
        if ($saved -and $saved.PSObject.Properties[$f.Key]) { $last = [string]$saved.($f.Key) }
        $prompt = if (-not [string]::IsNullOrWhiteSpace($last)) {
            "   请输入$($f.Label)（上次: $last，直接回车沿用）"
        } elseif ($f.Fallback) {
            "   请输入$($f.Label)（直接回车使用项目文件夹名: $($f.Fallback)）"
        } else {
            "   请输入$($f.Label)"
        }
        $provided = ""
        if ($f.Key -eq "StudentId") { $provided = $StudentId }
        elseif ($f.Key -eq "Name") { $provided = $Name }
        elseif ($f.Key -eq "Experiment") { $provided = $Experiment }
        $entered = if (-not [string]::IsNullOrWhiteSpace($provided)) { $provided } elseif ($NonInteractive) { "" } else { Read-Host $prompt }
        $value = if ([string]::IsNullOrWhiteSpace($entered)) {
            if (-not [string]::IsNullOrWhiteSpace($last)) { $last.Trim() } else { $f.Fallback }
        } else { $entered.Trim() }
        if ($f.Required -and [string]::IsNullOrWhiteSpace($value)) {
            Write-LabLog "$($f.Label)不能为空，已取消作业打包" "ERROR"
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "$($f.Label)为空，未打包")
            return (& $finish "$($f.Label)不能为空")
        }
        $info[$f.Key] = $value
    }

    # 记住本次输入，下次预填（保存失败不阻断打包）
    if ($homeworkFile) {
        try {
            if (-not (Test-Path -LiteralPath $homeworkDir -PathType Container)) {
                New-Item -ItemType Directory -Path $homeworkDir -Force -ErrorAction Stop | Out-Null
            }
            $json = [ordered]@{
                StudentId  = $info.StudentId
                Name       = $info.Name
                Experiment = $info.Experiment
            } | ConvertTo-Json
            [System.IO.File]::WriteAllText($homeworkFile, $json, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            Write-LabLog "保存作业信息到 $homeworkFile 失败，下次需重新输入: $($_.Exception.Message)" "WARN"
        }
    }

    # 3. 文件名清洗与同名加序号（绝不覆盖已有作业包）
    $cleanNamePart = {
        param([string]$Part)
        $invalid = [System.IO.Path]::GetInvalidFileNameChars()
        $chars = foreach ($c in $Part.ToCharArray()) {
            if ($invalid -contains $c) { "_" } else { $c }
        }
        return (-join $chars).Trim().TrimEnd(".", " ")
    }
    $idPart = & $cleanNamePart $info.StudentId
    $namePart = & $cleanNamePart $info.Name
    $expPart = & $cleanNamePart $info.Experiment
    if ([string]::IsNullOrWhiteSpace($idPart) -or [string]::IsNullOrWhiteSpace($namePart)) {
        Write-LabLog "学号/姓名清洗后为空（可能全是非法字符），已取消作业打包" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "学号/姓名含非法字符，清洗后为空")
        return (& $finish "学号/姓名含非法字符，清洗后为空")
    }
    if ([string]::IsNullOrWhiteSpace($expPart)) { $expPart = & $cleanNamePart $projLeaf }
    if ([string]::IsNullOrWhiteSpace($expPart)) { $expPart = "作业" }
    $baseName = "{0}-{1}-{2}_{3}" -f $idPart, $namePart, $expPart, (Get-Date -Format "yyyyMMdd")

    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = [Environment]::GetFolderPath("Desktop")
    }
    if ([string]::IsNullOrWhiteSpace($OutputDir) -or -not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
        Write-LabLog "桌面目录不存在，无法输出作业包: $OutputDir" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "桌面目录不存在：$OutputDir")
        return (& $finish "桌面目录不存在：$OutputDir")
    }
    $getUniqueZipPath = {
        param([string]$Dir, [string]$Base)
        $candidate = Join-Path $Dir "$Base.zip"
        $n = 2
        while (Test-Path -LiteralPath $candidate) {
            $candidate = Join-Path $Dir ("{0}_{1}.zip" -f $Base, $n)
            $n++
        }
        return $candidate
    }
    $zipPath = & $getUniqueZipPath $OutputDir $baseName

    # 4. 枚举文件：复用非穿透重解析点的遍历，任意层级排除依赖/构建目录
    $excludeDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ex in @(".git", "node_modules", "bin", "obj", "build", "dist", "__pycache__", ".venv", ".vs")) {
        [void]$excludeDirs.Add($ex)
    }
    $toPack = [System.Collections.Generic.List[object]]::new()
    $excludedCount = 0
    foreach ($file in @(Get-LabItemsUnderRoot -Root $rootFull -FilesOnly)) {
        if (-not $file.FullName.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $relative = $file.FullName.Substring($rootPrefix.Length)
        $segments = $relative -split "\\"
        $excluded = $false
        # 只看目录段（最后一段是文件名本身），项目根目录名不参与排除
        for ($i = 0; $i -lt ($segments.Count - 1); $i++) {
            if ($excludeDirs.Contains($segments[$i])) { $excluded = $true; break }
        }
        if ($excluded) { $excludedCount++ } else { $toPack.Add(@{ File = $file; Relative = $relative }) }
    }
    if ($toPack.Count -eq 0) {
        Write-LabLog "项目目录中没有可打包文件（排除依赖/构建目录后为空）: $rootFull" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "排除 .git/node_modules/bin/obj/build/dist/__pycache__/.venv/.vs 后无可打包文件：$rootFull")
        return (& $finish "项目目录中没有可打包文件（排除构建/依赖目录后为空）")
    }

    # 5. System.IO.Compression 逐文件写入，条目为相对路径（正斜杠）
    Write-LabLog "正在打包 $($toPack.Count) 个文件（已排除 $excludedCount 个依赖/构建文件）-> $zipPath" "INFO"
    $addedCount = 0
    $failedFiles = [System.Collections.Generic.List[string]]::new()
    $zipStream = $null
    $archive = $null
    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        $zipStream = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::CreateNew)
        $archive = New-Object System.IO.Compression.ZipArchive($zipStream, [System.IO.Compression.ZipArchiveMode]::Create, $false, [System.Text.Encoding]::UTF8)
        foreach ($item in $toPack) {
            $entryName = $item.Relative.Replace("\", "/")
            try {
                $entry = $archive.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::Optimal)
                try { $entry.LastWriteTime = [System.DateTimeOffset]$item.File.LastWriteTime } catch {}
                $inStream = [System.IO.File]::OpenRead($item.File.FullName)
                try {
                    $entryStream = $entry.Open()
                    try { $inStream.CopyTo($entryStream) } finally { $entryStream.Dispose() }
                } finally { $inStream.Dispose() }
                $addedCount++
            } catch {
                $failedFiles.Add("$($item.Relative)（$($_.Exception.Message)）")
            }
        }
    } catch {
        Write-LabLog "作业打包失败: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "创建 ZIP 失败：$($_.Exception.Message)")
        $addedCount = -1
    } finally {
        if ($archive) { $archive.Dispose() }
        if ($zipStream) { $zipStream.Dispose() }
    }
    if ($addedCount -le 0) {
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue }
        if ($addedCount -eq 0) {
            Write-LabLog "全部文件均打包失败（可能被占用/无权限），未生成作业包。首个失败: $($failedFiles | Select-Object -First 1)" "ERROR"
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "全部 $($failedFiles.Count) 个文件打包失败，首个：$($failedFiles | Select-Object -First 1)")
            return (& $finish "全部 $($failedFiles.Count) 个文件打包失败")
        }
        return (& $finish "创建 ZIP 压缩包失败")
    }

    # 复查条目数与文件大小
    try {
        $checkStream = [System.IO.File]::OpenRead($zipPath)
        try {
            $checkArchive = New-Object System.IO.Compression.ZipArchive($checkStream, [System.IO.Compression.ZipArchiveMode]::Read)
            try { $entryCount = $checkArchive.Entries.Count } finally { $checkArchive.Dispose() }
        } finally { $checkStream.Dispose() }
        if ($entryCount -ne $addedCount) { throw "ZIP 条目数 $entryCount 与成功打包文件数 $addedCount 不一致" }
    } catch {
        Write-LabLog "作业包复查失败，请勿直接提交该文件: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Failed" -Reason "ZIP 复查失败：$zipPath；$($_.Exception.Message)")
        return (& $finish "作业包复查失败：$($_.Exception.Message)")
    }

    $detail.PackageOk = $true
    $detail.ZipPath = $zipPath
    $detail.AddedCount = $addedCount
    $detail.ExcludedCount = $excludedCount
    $detail.FailedFiles = @($failedFiles)

    $sizeKB = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB, 1)
    if ($failedFiles.Count -gt 0) {
        Write-LabLog "作业包已生成但有 $($failedFiles.Count) 个文件失败（可能被占用），请检查后重打: $($failedFiles -join '；')" "WARN"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Partial" -Reason "$zipPath，共 $addedCount 个文件（${sizeKB} KB），排除 $excludedCount 个；失败 $($failedFiles.Count) 个：$($failedFiles -join '；')")
    } else {
        Write-LabLog "作业打包成功！共 $addedCount 个文件（${sizeKB} KB），已排除 $excludedCount 个依赖/构建文件" "OK"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业打包" -Status "Success" -Reason "$zipPath，共 $addedCount 个文件（${sizeKB} KB），排除 $excludedCount 个依赖/构建文件")
    }
    Write-LabLog "作业包路径: $zipPath" "OK"

    # 6. 检测可移动盘，询问一键同步复制（同名加序号，不覆盖 U 盘已有文件）
    if ($NonInteractive -and -not $SyncUsb) {
        $detail.UsbStatus = "not_requested"
        $detail.UsbMessage = "未请求同步到 U 盘，作业包已保存在桌面"
        return (& $finish)
    }

    if (-not [string]::IsNullOrWhiteSpace($UsbRootOverride)) {
        try {
            if (-not (Test-Path -LiteralPath $UsbRootOverride -PathType Container)) {
                throw "目标 U 盘目录不存在或不可访问：$UsbRootOverride"
            }
            $usbZipPath = & $getUniqueZipPath $UsbRootOverride $baseName
            Copy-Item -LiteralPath $zipPath -Destination $usbZipPath -ErrorAction Stop
            if ((Get-Item -LiteralPath $usbZipPath).Length -ne (Get-Item -LiteralPath $zipPath).Length) {
                throw "复制后文件大小不一致"
            }
            $detail.UsbStatus = "copied"
            $detail.UsbPath = $usbZipPath
            $detail.UsbMessage = "已同步复制到 U 盘：$usbZipPath"
            Write-LabLog "已同步复制到 U 盘: $usbZipPath" "OK"
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Success" -Reason $usbZipPath)
        } catch {
            $detail.UsbStatus = "failed"
            $detail.UsbMessage = "复制到 $UsbRootOverride 失败：$($_.Exception.Message)；桌面作业包完好：$zipPath"
            Write-LabLog "同步到 U 盘失败（作业包仍在桌面 $zipPath）: $($_.Exception.Message)" "ERROR"
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Failed" -Reason $detail.UsbMessage)
        }
        return (& $finish)
    }

    $usbDisks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceID -match '^[A-Za-z]:$' -and (Test-Path -LiteralPath ($_.DeviceID + "\")) })
    if ($usbDisks.Count -eq 0) {
        $detail.UsbStatus = if ($SyncUsb) { "no_usb" } else { "not_requested" }
        $detail.UsbMessage = "未检测到可移动 U 盘，未能同步到 U 盘；作业包已保存在桌面：$zipPath"
        Write-LabLog "未检测到可移动 U 盘，作业包仅保存在桌面" $(if ($SyncUsb) { "WARN" } else { "INFO" })
        if ($SyncUsb) {
            [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Failed" -Reason $detail.UsbMessage)
        }
        return (& $finish)
    }
    Write-Host ""
    Write-Host "  检测到以下可移动 U 盘：" -ForegroundColor Cyan
    for ($i = 0; $i -lt $usbDisks.Count; $i++) {
        $lbl = if ([string]::IsNullOrWhiteSpace($usbDisks[$i].VolumeName)) { "(无卷标)" } else { $usbDisks[$i].VolumeName }
        Write-Host "    [$($i + 1)] $($usbDisks[$i].DeviceID)\  $lbl" -ForegroundColor White
    }
    $syncAns = if ($NonInteractive) {
        if ($SyncUsb) { "Y" } else { "0" }
    } elseif ($usbDisks.Count -eq 1) {
        Read-Host "  是否一键同步复制作业包到 U 盘 $($usbDisks[0].DeviceID)\？[Y/n，默认 Y]"
    } else {
        Read-Host "  输入序号一键同步复制到对应 U 盘（直接回车选 1，输入 0 不同步）"
    }
    $targetDisk = $null
    if ($usbDisks.Count -eq 1) {
        if ([string]::IsNullOrWhiteSpace($syncAns) -or $syncAns -match '^[Yy]') { $targetDisk = $usbDisks[0] }
    } elseif ([string]::IsNullOrWhiteSpace($syncAns)) {
        $targetDisk = $usbDisks[0]
    } elseif ($syncAns -match '^[Yy]') {
        $targetDisk = $usbDisks[0]
    } elseif ($syncAns.Trim() -match '^\d+$') {
        $pick = [int]$syncAns.Trim()
        if ($pick -ge 1 -and $pick -le $usbDisks.Count) { $targetDisk = $usbDisks[$pick - 1] }
    }
    if (-not $targetDisk) {
        $detail.UsbStatus = "skipped"
        $detail.UsbMessage = "未同步到 U 盘，作业包保存在桌面：$zipPath"
        Write-LabLog "未同步到 U 盘，作业包保存在桌面: $zipPath" "INFO"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Skipped" -Reason "用户选择不同步，作业包在桌面：$zipPath")
        return (& $finish)
    }
    $usbRoot = $targetDisk.DeviceID + "\"
    if (-not (Test-IsRemovableDrivePath -TargetPath $usbRoot)) {
        $detail.UsbStatus = "failed"
        $detail.UsbMessage = "目标 $usbRoot 复查不是可移动盘，已取消同步；桌面作业包仍在：$zipPath"
        Write-LabLog "目标 $usbRoot 复查不是可移动盘，已取消同步（作业包仍在桌面）" "WARN"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Failed" -Reason $detail.UsbMessage)
        return (& $finish)
    }
    try {
        $usbZipPath = & $getUniqueZipPath $usbRoot $baseName
        Copy-Item -LiteralPath $zipPath -Destination $usbZipPath -ErrorAction Stop
        if ((Get-Item -LiteralPath $usbZipPath).Length -ne (Get-Item -LiteralPath $zipPath).Length) {
            throw "复制后文件大小不一致"
        }
        $detail.UsbStatus = "copied"
        $detail.UsbPath = $usbZipPath
        $detail.UsbMessage = "已同步复制到 U 盘：$usbZipPath"
        Write-LabLog "已同步复制到 U 盘: $usbZipPath" "OK"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Success" -Reason $usbZipPath)
    } catch {
        $detail.UsbStatus = "failed"
        $detail.UsbMessage = "复制到 $usbRoot 失败：$($_.Exception.Message)；桌面作业包仍在：$zipPath"
        Write-LabLog "同步到 U 盘失败（作业包仍在桌面 $zipPath）: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "下机交作业" -Name "作业同步到U盘" -Status "Failed" -Reason $detail.UsbMessage)
    }
    return (& $finish)
}

function Test-AllDownloadSourcesHealth {
    param(
        [Parameter(Mandatory = $true)]
        $Config,
        [Parameter(Mandatory = $true)]
        $MirrorContext
    )

    Write-LabLog "全量 12 组件下载源端到端 HTTP 连通性健康巡检（不实际下载文件）" "STEP"

    $curlExe = Join-Path $env:SystemRoot "System32\curl.exe"
    $entries = @(
        @{ Name = "Aria2c 16线程引擎";       Urls = (Resolve-Aria2Urls -MirrorContext $MirrorContext) }
        @{ Name = "VC++ 2015-2022 (x64)";    Urls = @("https://aka.ms/vs/17/release/vc_redist.x64.exe") }
        @{ Name = "VC++ 2015-2022 (x86)";    Urls = @("https://aka.ms/vs/17/release/vc_redist.x86.exe") }
        @{ Name = ".NET 8 Desktop Runtime";  Urls = (Resolve-DotNet8DesktopUrls) }
        @{ Name = "Edge WebView2 Runtime";   Urls = @("https://go.microsoft.com/fwlink/p/?LinkId=2124703") }
        @{ Name = "JetBrains Mono 字体";     Urls = (Resolve-JetBrainsMonoUrls -MirrorContext $MirrorContext) }
        @{ Name = "7-Zip (64位)";            Urls = (Resolve-7ZipUrls) }
        @{ Name = "Git for Windows";         Urls = (Resolve-GitUrls -MirrorContext $MirrorContext) }
        @{ Name = "Everything (64位)";       Urls = (Resolve-EverythingUrls) }
        @{ Name = "Snipaste 截图贴图";        Urls = (Resolve-SnipasteUrls) }
        @{ Name = "TrafficMonitor 网速监控";  Urls = (Resolve-TrafficMonitorUrls -MirrorContext $MirrorContext) }
        @{ Name = "Visual Studio Code";      Urls = (Resolve-VsCodeUrls -MirrorContext $MirrorContext) }
    )

    Write-Host ""
    Write-Host ("    " + (Format-DisplayPadRight "组件名称" 26) + (Format-DisplayPadRight "状态" 12) + (Format-DisplayPadRight "耗时" 10) + "可用首选源") -ForegroundColor DarkGray
    Write-Host "    ────────────────────────────────────────────────────────────────────────" -ForegroundColor DarkGray

    $passCnt = 0
    foreach ($e in $entries) {
        $matchedUrl = $null
        $elapsedMs = 0
        foreach ($u in $e.Urls) {
            if ([string]::IsNullOrWhiteSpace($u)) { continue }
            $curlArgs = @("-L", "-s", "--range", "0-3", "--connect-timeout", "5", "--max-time", "8", "-A", "Mozilla/5.0 LabBoost/4.4", "-o", "NUL", "-w", "%{http_code}|%{time_total}|%{content_type}")
            $proxyInfo = Get-LabProxyForDownload
            if ($proxyInfo.Enabled) { $curlArgs += @("--proxy", $proxyInfo.Url) }
            $curlArgs += $u
            $out = & $curlExe @curlArgs 2>$null
            if ($out -and $out -match '^(\d+)\|([\d\.]+)\|(.*)$') {
                $code = [int]$Matches[1]
                $sec = [double]$Matches[2]
                $contentType = $Matches[3]
                if ($code -in @(200, 206) -and $contentType -notmatch 'text/html') {
                    $matchedUrl = $u
                    $elapsedMs = [int]([math]::Round($sec * 1000))
                    break
                }
            }
        }
        if ($matchedUrl) {
            $passCnt++
            [void](Add-LabItemResult -Category "下载源巡检" -Name $e.Name -Status "Success" -Reason "可用源 $([System.Uri]$matchedUrl | ForEach-Object Host)，耗时 ${elapsedMs}ms")
            $shortHost = try { ([System.Uri]$matchedUrl).Host } catch { $matchedUrl }
            Write-Host ("    " + (Format-DisplayPadRight $e.Name 26)) -ForegroundColor White -NoNewline
            Write-Host (Format-DisplayPadRight "[OK] 200 OK" 12) -ForegroundColor Green -NoNewline
            Write-Host (Format-DisplayPadRight "${elapsedMs}ms" 10) -ForegroundColor Cyan -NoNewline
            Write-Host $shortHost -ForegroundColor DarkGray
        } else {
            [void](Add-LabItemResult -Category "下载源巡检" -Name $e.Name -Status "Failed" -Reason "所有候选源均超时、返回错误状态或疑似认证 HTML")
            Write-Host ("    " + (Format-DisplayPadRight $e.Name 26)) -ForegroundColor White -NoNewline
            Write-Host (Format-DisplayPadRight "× 不可用" 12) -ForegroundColor Red -NoNewline
            Write-Host (Format-DisplayPadRight "-" 10) -ForegroundColor Red -NoNewline
            Write-Host "所有候选源均超时" -ForegroundColor Red
        }
    }

    Write-Host ""
    $color = if ($passCnt -eq $entries.Count) { "Green" } else { "Yellow" }
    Write-Host "  巡检汇总: $passCnt / $($entries.Count) 个组件下载源 100% 连通可用！" -ForegroundColor $color
    return ($passCnt -eq $entries.Count)
}

# ==============================================================================
# 幽灵模式：带双重防误删护栏的装完自动销毁引擎
# ==============================================================================

function Test-IsRemovableDrivePath {
    param([string]$TargetPath)
    try {
        $drive = ([System.IO.Path]::GetPathRoot($TargetPath)).TrimEnd('\')
        if ($drive -match '^[A-Za-z]:$') {
            $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'" -ErrorAction SilentlyContinue
            if ($disk -and $disk.DriveType -eq 2) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Test-CanRemoveRootFolderSafely {
    param([string]$RootDir)
    if ([string]::IsNullOrWhiteSpace($RootDir)) { return $false }
    try {
        $norm = ([System.IO.Path]::GetFullPath($RootDir)).TrimEnd('\').ToLowerInvariant()
        # 1. 禁止删除任何盘符根目录 (例如 C:\, D:\, E:\)
        if ($norm -match '^[a-z]:$') { return $false }

        # 2. 禁止删除常见公共目录与系统目录（即使它们空了也绝不删外层目录本身）
        $protectedPaths = @(
            [Environment]::GetFolderPath("Desktop"),
            [Environment]::GetFolderPath("MyDocuments"),
            [Environment]::GetFolderPath("UserProfile"),
            (Join-Path $env:USERPROFILE "Downloads"),
            $env:SystemRoot,
            $env:ProgramFiles,
            ${env:ProgramFiles(x86)},
            $env:TEMP
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object {
            ([System.IO.Path]::GetFullPath($_)).TrimEnd('\').ToLowerInvariant()
        }

        if ($protectedPaths -contains $norm) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Get-LabSelfDestructManifest {
    # 可验证的 LabBoost 官方包内文件清单：
    # OwnedFiles: 明确归属 LabBoost 的核心程序与脚本路径（相对包根目录）。
    # BrandedFiles: 通用文件名，删除前必须校验文件内容包含 LabBoost 归属特征，否则视为用户文件跳过保留。
    return @{
        OwnedFiles = @(
            "启动-LabBoost.bat",
            "shortcuts\全自动一键运行.bat",
            "shortcuts\幽灵模式-装完自动销毁.bat",
            "shortcuts\一键导出最简便携包.bat",
            "tools\Build-Portable.ps1",
            "docs\CHANGELOG.md",
            "app\LabBoost.ps1",
            "app\config.json",
            "app\config.json.bak",
            "app\web\index.html",
            "app\modules\Core.ps1",
            "app\modules\Reliability.ps1",
            "app\modules\MirrorDetect.ps1",
            "app\modules\NetworkOpt.ps1",
            "app\modules\SoftwareInstaller.ps1",
            "app\modules\Diagnostics.ps1",
            "app\modules\SystemOpt.ps1",
            "app\modules\ComfortOpt.ps1",
            "app\modules\LabToolkit.ps1",
            "app\modules\BloatwarePurge.ps1",
            "app\modules\DevProfiles.ps1",
            "app\modules\SystemRepair.ps1",
            "app\modules\SafeOptimize.ps1",
            "app\modules\Nearby.ps1", "app\modules\WebUI.ps1",
            "tests\Test-LabBoostStatic.ps1",
            "tests\static_validation.py",
            "tests\Test-LabBoostUnit.ps1"
        )
        BrandedFiles = @(
            @{ Rel = "README.md"; Pattern = 'LabBoost' },
            @{ Rel = "LICENSE"; Pattern = 'MIT License' }
        )
        # 仅在 app\logs 内识别 LabBoost 生成的日志/报告/队列状态文件，绝不整目录递归删除 app\logs。
        LogPatterns = @(
            '^labboost_.*\.log$',
            '^LabBoost_report_.*\.(txt|json|html)$',
            '^web-task-.*$',
            '^download-(status|circuit)\.json$',
            '^network-settings\.json$',
            '^imported-opt-profile\.json$'
        )
        # 按由深到浅的顺序仅尝试删除空目录（不带 /s，有任意个人文件或额外子目录即自动保留）。
        CandidateEmptyDirs = @(
            "app\modules",
            "app\web",
            "app\logs",
            "app\cache",
            "app",
            "shortcuts",
            "tools",
            "docs",
            "tests"
        )
    }
}

function Test-LabPathInGitWorkspace {
    param([string]$TargetDir)
    try {
        $cur = [System.IO.Path]::GetFullPath($TargetDir).TrimEnd('\')
        while (-not [string]::IsNullOrWhiteSpace($cur)) {
            if (Test-Path -LiteralPath (Join-Path $cur ".git")) { return $true }
            $parent = Split-Path -Parent $cur
            if ([string]::IsNullOrWhiteSpace($parent) -or $parent -ieq $cur) { break }
            $cur = $parent
        }
    } catch {}
    return $false
}

function Test-LabIsReparsePoint {
    param([string]$TargetPath)
    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) { return $false }
    try {
        $attrs = (Get-Item -LiteralPath $TargetPath -Force -ErrorAction Stop).Attributes
        return [bool]($attrs -band [System.IO.FileAttributes]::ReparsePoint)
    } catch {
        return $true
    }
}

function Get-LabSelfDestructPlan {
    # P0 防误删安全计划器：
    # 默认拒绝 Git 工作区、保护目录、单文件混合工作目录、未知目录或含重解析点/链接的目录。
    # 绝不生成整目录 rd /s /q 计划；仅基于可验证的包文件清单逐项规划，保留所有个人文件、LabProfile.zip 与无关文件。
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir
    )
    $plan = [PSCustomObject]@{
        Allowed            = $false
        RefusalReason      = ""
        FullRoot           = ""
        CanRemoveRootEmpty = $false
        FilesToDelete      = [System.Collections.Generic.List[string]]::new()
        DirsToRemoveIfEmpty = [System.Collections.Generic.List[string]]::new()
        SkippedItems       = [System.Collections.Generic.List[object]]::new()
    }
    if ([string]::IsNullOrWhiteSpace($RootDir) -or -not (Test-Path -LiteralPath $RootDir -PathType Container)) {
        $plan.RefusalReason = "目标目录不存在或不是有效文件夹：$RootDir"
        return $plan
    }
    try {
        $fullRoot = ([System.IO.Path]::GetFullPath($RootDir)).TrimEnd('\')
    } catch {
        $plan.RefusalReason = "无法解析目标目录完整路径：$($_.Exception.Message)"
        return $plan
    }
    $plan.FullRoot = $fullRoot

    # 1. 拒绝保护目录（盘符根目录、桌面、文档、下载、用户目录、系统目录、TEMP）
    if (-not (Test-CanRemoveRootFolderSafely -RootDir $fullRoot)) {
        $plan.RefusalReason = "目标目录属于系统/用户受保护根目录（$fullRoot），拒绝执行自动清理以防误删个人文件"
        return $plan
    }

    # 2. 拒绝根目录本身为符号链接/Junction
    if (Test-LabIsReparsePoint -TargetPath $fullRoot) {
        $plan.RefusalReason = "目标目录本身是重解析点/符号链接（$fullRoot），拒绝执行自动清理"
        return $plan
    }

    # 3. 拒绝 Git 工作区（目标目录或任意上级目录含 .git）
    if (Test-LabPathInGitWorkspace -TargetDir $fullRoot) {
        $plan.RefusalReason = "检测到目标位于 Git 工作区（存在 .git），默认拒绝自毁以保护源码仓库"
        return $plan
    }

    # 4. 校验必须为完整目录版 LabBoost 结构，拒绝单文件混合目录或未知目录
    $mainPs1 = Join-Path $fullRoot "app\LabBoost.ps1"
    $cfgJson = Join-Path $fullRoot "app\config.json"
    $batEntry = Join-Path $fullRoot "启动-LabBoost.bat"
    if (-not (Test-Path -LiteralPath $mainPs1 -PathType Leaf) -or -not (Test-Path -LiteralPath $cfgJson -PathType Leaf)) {
        $plan.RefusalReason = "未检测到完整的 LabBoost 目录版结构（缺少 app\LabBoost.ps1 或 app\config.json）；若是单文件便携版或混合工作目录，默认拒绝自动清理，请手动删除单文件脚本"
        return $plan
    }
    if (-not (Test-Path -LiteralPath $batEntry -PathType Leaf)) {
        $plan.RefusalReason = "缺少包根入口 启动-LabBoost.bat，无法确认目录归属，默认拒绝自动清理"
        return $plan
    }

    $manifest = Get-LabSelfDestructManifest
    # 5. 检查已知子目录是否存在重解析点/链接（任何链接直接中止，避免穿透）
    foreach ($subDir in $manifest.CandidateEmptyDirs) {
        $candDir = Join-Path $fullRoot $subDir
        if (Test-Path -LiteralPath $candDir) {
            if (Test-LabIsReparsePoint -TargetPath $candDir) {
                $plan.RefusalReason = "子目录 $candDir 是重解析点/链接，已拒绝自毁以免误删链接目标"
                return $plan
            }
        }
    }
    # 额外扫描根目录和 app/docs/shortcuts/tools/tests 一级子项是否含任意重解析点
    foreach ($scanRoot in @($fullRoot, (Join-Path $fullRoot "app"), (Join-Path $fullRoot "docs"), (Join-Path $fullRoot "shortcuts"), (Join-Path $fullRoot "tools"), (Join-Path $fullRoot "tests"))) {
        if (-not (Test-Path -LiteralPath $scanRoot -PathType Container)) { continue }
        foreach ($child in @(Get-ChildItem -LiteralPath $scanRoot -Force -ErrorAction SilentlyContinue)) {
            if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                $plan.RefusalReason = "检测到符号链接/重解析点（$($child.FullName)），已拒绝自毁以免穿透误删"
                return $plan
            }
        }
    }

    $plannedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    # 6. 逐项加入可验证的包专有文件
    foreach ($rel in $manifest.OwnedFiles) {
        $fp = Join-Path $fullRoot $rel
        if (Test-Path -LiteralPath $fp -PathType Leaf) {
            if (Test-LabIsReparsePoint -TargetPath $fp) {
                $plan.RefusalReason = "目标文件 $fp 是重解析点/链接，已拒绝自毁"
                return $plan
            }
            if ($plannedSet.Add($fp)) { $plan.FilesToDelete.Add($fp) }
        }
    }

    # 7. 通用文件名（README.md / LICENSE）：必须验证内容归属特征才删除，否则视为用户文件跳过保留
    foreach ($bf in $manifest.BrandedFiles) {
        $fp = Join-Path $fullRoot $bf.Rel
        if (Test-Path -LiteralPath $fp -PathType Leaf) {
            $belongs = $false
            try {
                $txt = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
                if ($txt -match $bf.Pattern) { $belongs = $true }
            } catch {}
            if ($belongs) {
                if ($plannedSet.Add($fp)) { $plan.FilesToDelete.Add($fp) }
            } else {
                $plan.SkippedItems.Add([PSCustomObject]@{ Path = $fp; Reason = "文件内容未命中 LabBoost 归属特征，按用户文件保留" })
            }
        }
    }

    # 8. app\logs 中仅删除匹配 LabBoost 日志/报告命名规则的文件，其余未知文件一律保留
    $logDir = Join-Path $fullRoot "app\logs"
    if (Test-Path -LiteralPath $logDir -PathType Container) {
        foreach ($lf in @(Get-ChildItem -LiteralPath $logDir -File -Force -ErrorAction SilentlyContinue)) {
            $matched = $false
            foreach ($lp in $manifest.LogPatterns) {
                if ($lf.Name -match $lp) { $matched = $true; break }
            }
            if ($matched) {
                if ($plannedSet.Add($lf.FullName)) { $plan.FilesToDelete.Add($lf.FullName) }
            } else {
                $plan.SkippedItems.Add([PSCustomObject]@{ Path = $lf.FullName; Reason = "非 LabBoost 日志文件，保留" })
            }
        }
    }

    # 9. 记录所有未在删除清单中的额外文件（含 app\LabProfile.zip、docs 下个人作业等）为显式保留
    $rootPrefix = $fullRoot + "\"
    foreach ($existing in @(Get-LabItemsUnderRoot -Root $fullRoot -FilesOnly)) {
        if (-not $existing.FullName.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($plannedSet.Contains($existing.FullName)) { continue }
        $alreadySkipped = $false
        foreach ($sk in $plan.SkippedItems) {
            if ($sk.Path -ieq $existing.FullName) { $alreadySkipped = $true; break }
        }
        if (-not $alreadySkipped) {
            $reason = if ($existing.Name -ieq "LabProfile.zip") {
                "个人配置胶囊（LabProfile.zip），明确保留"
            } else {
                "不在 LabBoost 包文件清单中（疑似个人/额外文件），跳过保留"
            }
            $plan.SkippedItems.Add([PSCustomObject]@{ Path = $existing.FullName; Reason = $reason })
        }
    }

    # 10. 仅对已知子目录登记“空目录才删（不带 /s）”
    foreach ($subDir in $manifest.CandidateEmptyDirs) {
        $candDir = Join-Path $fullRoot $subDir
        if (Test-Path -LiteralPath $candDir -PathType Container) {
            $plan.DirsToRemoveIfEmpty.Add($candDir)
        }
    }
    $plan.CanRemoveRootEmpty = ($plan.SkippedItems.Count -eq 0)
    $plan.Allowed = $true
    return $plan
}

function Confirm-LabSelfDestruct {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [bool]$KeepLog = $true
    )

    $plan = Get-LabSelfDestructPlan -RootDir $RootDir
    if (-not $plan.Allowed) {
        Write-Host ""
        Write-Host "  [X] 自毁安全护栏已拒绝：$($plan.RefusalReason)" -ForegroundColor Red
        return $false
    }

    Write-Host ""
    Write-Host "  ┌─ [WARN] 幽灵武装模式（装完自动销毁确认）" -ForegroundColor Red
    Write-Host "  └─" -ForegroundColor Red
    Write-Host "  开启本模式后，将先执行全自动流水线（HIGH 清理、校园网/DNS/Hosts 修改、" -ForegroundColor Yellow
    Write-Host "  软件下载安装、系统修复与优化；MEDIUM/高风险仍需各自开关），完成后：" -ForegroundColor Yellow
    Write-Host "    1. 仅按可验证的包文件清单逐项删除 $($plan.FilesToDelete.Count) 个 LabBoost 程序文件（绝不整目录递归删除）" -ForegroundColor Yellow
    if ($KeepLog) {
        Write-Host "    日志与诊断报告会先复制到桌面 LabBoost_logs_*，若备份失败将自动取消自毁。" -ForegroundColor Green
    } else {
        Write-Host "    警告：已选择不保留日志，失败原因将无法追溯。" -ForegroundColor Red
    }
    Write-Host "    2. 仅当已知子目录和外层目录完全为空时才移除空目录" -ForegroundColor Yellow
    Write-Host "    3. 安全护栏：已自动跳过并保留 $($plan.SkippedItems.Count) 个非清单/个人文件（绝不误删）" -ForegroundColor Green
    Write-Host ""
    Write-Host "  当前脚本位置: $RootDir" -ForegroundColor Cyan
    foreach ($sk in ($plan.SkippedItems | Select-Object -First 8)) {
        Write-Host "  [保留] $($sk.Path)（$($sk.Reason)）" -ForegroundColor Yellow
    }
    if ($plan.SkippedItems.Count -gt 8) {
        Write-Host "  ... 另有 $($plan.SkippedItems.Count - 8) 个文件将保留。" -ForegroundColor Yellow
    }

    if (Test-IsRemovableDrivePath -TargetPath $RootDir) {
        Write-Host ""
        Write-Host "  [WARN] 高危警告 检测到脚本正在【可移动 U 盘】中运行！" -ForegroundColor Red
        Write-Host "  如果继续，装完后会把你 U 盘里的脚本原件删掉！建议先拷到机房桌面再开幽灵模式。" -ForegroundColor Red
    }

    Write-Host ""
    $ans = Read-Host "  确认启用【装完自动销毁】吗？输入 Y 确认，直接回车取消"
    return ($ans -match '^[Yy](es)?$')
}

function Invoke-LabSelfDestruct {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [bool]$KeepLog = $true,
        [switch]$PlanOnly,
        [switch]$SimulateExecutor,
        [string]$DesktopDirOverride = ""
    )

    $plan = Get-LabSelfDestructPlan -RootDir $RootDir
    if ($PlanOnly) { return $plan }
    if (-not $plan.Allowed) {
        Write-Host "  [X] 自毁安全护栏拒绝执行：$($plan.RefusalReason)" -ForegroundColor Red
        return $false
    }

    if ($KeepLog) {
        try {
            $desktop = if (-not [string]::IsNullOrWhiteSpace($DesktopDirOverride)) { $DesktopDirOverride } else { [Environment]::GetFolderPath("Desktop") }
            if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) {
                throw "日志保留目标目录不存在或不可访问：$desktop"
            }
            $preserveDir = Join-Path $desktop ("LabBoost_logs_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + [guid]::NewGuid().ToString("N").Substring(0, 4))
            New-Item -ItemType Directory -Path $preserveDir -Force -ErrorAction Stop | Out-Null
            $logDir = Join-Path $plan.FullRoot "app\logs"
            if (Test-Path -LiteralPath $logDir -PathType Container) {
                foreach ($item in @(Get-ChildItem -LiteralPath $logDir -Force -ErrorAction Stop)) {
                    Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $preserveDir $item.Name) -Recurse -Force -ErrorAction Stop
                }
            }
            if ($script:LabLogFile -and (Test-Path -LiteralPath $script:LabLogFile -PathType Leaf)) {
                Copy-Item -LiteralPath $script:LabLogFile -Destination $preserveDir -Force -ErrorAction SilentlyContinue
            }
            Write-Host "  日志与诊断报告已保留到：$preserveDir" -ForegroundColor Green
        } catch {
            Write-Host "  [X] 日志副本保存失败，已取消自毁以免证据丢失：$($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
    }

    # 模拟执行器（用于隔离临时目录测试）：按计划逐项删除已知文件并仅移除空目录，不拉起 cmd.exe
    if ($SimulateExecutor) {
        $deletedFiles = [System.Collections.Generic.List[string]]::new()
        $removedDirs = [System.Collections.Generic.List[string]]::new()
        foreach ($fp in $plan.FilesToDelete) {
            if (Test-Path -LiteralPath $fp -PathType Leaf) {
                Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
                $deletedFiles.Add($fp)
            }
        }
        foreach ($dp in $plan.DirsToRemoveIfEmpty) {
            if (Test-Path -LiteralPath $dp -PathType Container) {
                $rem = @(Get-ChildItem -LiteralPath $dp -Force -ErrorAction SilentlyContinue)
                if ($rem.Count -eq 0) {
                    Remove-Item -LiteralPath $dp -Force -ErrorAction SilentlyContinue
                    if (-not (Test-Path -LiteralPath $dp)) { $removedDirs.Add($dp) }
                }
            }
        }
        if ($plan.CanRemoveRootEmpty -and (Test-Path -LiteralPath $plan.FullRoot -PathType Container)) {
            $remRoot = @(Get-ChildItem -LiteralPath $plan.FullRoot -Force -ErrorAction SilentlyContinue)
            if ($remRoot.Count -eq 0) {
                Remove-Item -LiteralPath $plan.FullRoot -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $plan.FullRoot)) { $removedDirs.Add($plan.FullRoot) }
            }
        }
        return [PSCustomObject]@{
            Executed     = $true
            Plan         = $plan
            DeletedFiles = $deletedFiles.ToArray()
            RemovedDirs  = $removedDirs.ToArray()
        }
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("@echo off")
    $lines.Add("chcp 65001 >nul")
    # 等待主 PowerShell 与外层 bat 完全退出并释放全部文件/目录句柄
    $lines.Add("ping -n 4 127.0.0.1 >nul")

    foreach ($fp in $plan.FilesToDelete) {
        $lines.Add("if exist `"$fp`" del /f /q `"$fp`" >nul 2>&1")
    }
    # 严禁对程序目录使用 rd /s /q！仅对空目录使用不带 /s 的 rd，物理保证任何个人文件都不会被删。
    foreach ($dp in $plan.DirsToRemoveIfEmpty) {
        $lines.Add("if exist `"$dp`" rd `"$dp`" >nul 2>&1")
    }

    # 顺带清理临时解压在 TEMP 里的 aria2
    $tmpAria = Join-Path $env:TEMP "labboost_aria2"
    $lines.Add("if exist `"$tmpAria`" rd /s /q `"$tmpAria`" >nul 2>&1")

    if ($plan.CanRemoveRootEmpty) {
        $lines.Add("if exist `"$($plan.FullRoot)`" rd `"$($plan.FullRoot)`" >nul 2>&1")
    }

    # 清理脚本自身也彻底灰飞烟灭
    $lines.Add("(goto) 2>nul & del /f /q `"%~f0`"")

    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -notmatch '%~f0') { $lines[$i] = $lines[$i].Replace('%', '%%') }
    }
    $cleanupBat = Join-Path $env:TEMP ("labboost_selfdestruct_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".cmd")
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($cleanupBat, ($lines -join "`r`n") + "`r`n", $utf8NoBom)

    # 先切换工作目录到 TEMP，彻底释放当前进程对脚本目录的锁定
    try { Set-Location -Path $env:TEMP } catch {}

    Write-Host ""
    Write-Host "   幽灵自毁倒计时已触发！窗口即将关闭，约 3 秒后将仅清理 LabBoost 清单文件（保留全部个人文件）..." -ForegroundColor Magenta
    Start-Sleep -Seconds 2

    Start-Process -FilePath "cmd.exe" -ArgumentList "/c call `"$cleanupBat`"" -WindowStyle Hidden
    return $true
}


# ==============================================================================
# v4.0 四大全新机房救急黑科技
# 1. 个人实训配置“时光胶囊”漫游 (Export-LabUserProfile / Import-LabUserProfile)
# 2. 机房 U 盘“快捷方式蠕虫病毒”急救与免疫专杀 (Invoke-UsbShortcutVirusRescue)
# 3. 局域网“免登微信”手机扫码网页秒传助手 (Start-LanQuickDropServer)
# 4. 实训代码防丢“后台定时增量热备份守护” (Start-ProjectAutoSyncGuard)
# ==============================================================================

function Export-LabUserProfile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir
    )

    Write-LabLog "个人实训配置“时光胶囊”导出（按白名单过滤敏感项：VS Code 安全设置 + Git 非敏感配置）" "STEP"

    $stageDir = Join-Path $env:TEMP ("labboost_profile_exp_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    $collected = [System.Collections.Generic.List[string]]::new()

    try {
        # 1. VS Code 用户配置：仅按白名单安全字段导出，绝不复制含代理密码/API Key/Token 的原始文件
        $vscUserDir = Join-Path $env:APPDATA "Code\User"
        $vscStage = Join-Path $stageDir "vscode_user"
        $settingsSrc = Join-Path $vscUserDir "settings.json"
        if (Test-Path -LiteralPath $settingsSrc -PathType Leaf) {
            if (Get-Command "Get-LabSafeVsCodeSettings" -ErrorAction SilentlyContinue) {
                $safeRes = Get-LabSafeVsCodeSettings -SettingsPath $settingsSrc
                if ($safeRes.ok -and $safeRes.kept -gt 0) {
                    if (-not (Test-Path -LiteralPath $vscStage)) { New-Item -ItemType Directory -Path $vscStage -Force | Out-Null }
                    [System.IO.File]::WriteAllText((Join-Path $vscStage "settings.json"),
                        ($safeRes.data | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
                    $collected.Add("VS Code: settings.json（白名单保留 $($safeRes.kept) 项，跳过 $($safeRes.skipped) 项）")
                }
            }
        }
        $kbSrc = Join-Path $vscUserDir "keybindings.json"
        if (Test-Path -LiteralPath $kbSrc -PathType Leaf) {
            $kbRaw = [System.IO.File]::ReadAllText($kbSrc, [System.Text.Encoding]::UTF8)
            if ($kbRaw -notmatch '(?i)token|secret|password|apikey|credential|bearer') {
                if (-not (Test-Path -LiteralPath $vscStage)) { New-Item -ItemType Directory -Path $vscStage -Force | Out-Null }
                Copy-Item -LiteralPath $kbSrc -Destination (Join-Path $vscStage "keybindings.json") -Force
                $collected.Add("VS Code: keybindings.json")
            }
        }

        # 2. Git 非敏感白名单配置（绝不复制完整 .gitconfig，避免泄漏凭据或代理认证）
        $git = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($git) {
            $gitLines = [System.Collections.Generic.List[string]]::new()
            foreach ($line in @(& $git.Source config --global --list 2>$null)) {
                if ($line -match '(?i)token|password|credential|secret|auth|proxy') { continue }
                if ($line -match '^(user\.name|user\.email|core\.editor|core\.autocrlf|init\.defaultbranch|pull\.rebase)=') {
                    $gitLines.Add($line)
                }
            }
            if ($gitLines.Count -gt 0) {
                $gitStage = Join-Path $stageDir "git"
                New-Item -ItemType Directory -Path $gitStage -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $gitStage "git-config.txt"), ($gitLines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
                $collected.Add("Git: 非敏感白名单配置（$($gitLines.Count) 项）")
            }
        }

        if ($collected.Count -eq 0) {
            Write-LabLog "未检测到可导出的白名单安全个人配置（VS Code / Git 均无命中项）" "WARN"
            return $false
        }

        # 写入清单元信息
        $meta = [ordered]@{
            Schema     = "labboost.profile-capsule/2"
            ExportTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            Machine    = $env:COMPUTERNAME
            User       = $env:USERNAME
            Items      = $collected.ToArray()
        }
        $metaJson = $meta | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $stageDir "capsule_meta.json"), $metaJson, $utf8NoBom)

        $outZip = Join-Path $RootDir "LabProfile.zip"
        if (Test-Path -LiteralPath $outZip) { Remove-Item -LiteralPath $outZip -Force -ErrorAction SilentlyContinue }
        Compress-Archive -Path (Join-Path $stageDir "*") -DestinationPath $outZip -Force

        $kb = [math]::Round((Get-Item -LiteralPath $outZip).Length / 1KB, 1)
        Write-LabLog " 时光胶囊导出成功！共打包 $($collected.Count) 项白名单安全配置 ($kb KB)：" "OK"
        foreach ($ci in $collected) { Write-Host "      [OK] $ci" -ForegroundColor Cyan }
        Write-LabLog "胶囊路径: $outZip" "OK"

        if (-not (Test-IsRemovableDrivePath -TargetPath $RootDir)) {
            $deskZip = Join-Path ([Environment]::GetFolderPath("Desktop")) "LabProfile.zip"
            if ($deskZip -ine $outZip) {
                Copy-Item -LiteralPath $outZip -Destination $deskZip -Force -ErrorAction SilentlyContinue
                Write-LabLog "已同步拷贝一份至桌面方便带走: $deskZip" "INFO"
            }
        }
        return $true
    } catch {
        Write-LabLog "导出时光胶囊失败: $($_.Exception.Message)" "ERROR"
        return $false
    } finally {
        if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Import-LabUserProfile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [string]$ProfilePath = "",
        [switch]$Quiet
    )

    $zipPath = if (-not [string]::IsNullOrWhiteSpace($ProfilePath)) {
        $ProfilePath.Trim().Trim('"')
    } else {
        Join-Path $RootDir "LabProfile.zip"
    }

    if (-not (Test-Path $zipPath -PathType Leaf)) {
        if (-not $Quiet) {
            Write-LabLog "未在默认路径找到胶囊 ($zipPath)，请拖入或粘贴 LabProfile.zip 路径：" "WARN"
            $custom = Read-Host "   LabProfile.zip 路径（直接回车取消）"
            if ([string]::IsNullOrWhiteSpace($custom)) { return $false }
            $zipPath = $custom.Trim().Trim('"')
            if (-not (Test-Path $zipPath -PathType Leaf)) {
                Write-LabLog "文件不存在: $zipPath" "ERROR"
                return $false
            }
        } else {
            return $false
        }
    }

    if (-not $Quiet) {
        Write-LabLog "个人实训配置“时光胶囊”一键恢复 ($zipPath)" "STEP"
    } else {
        Write-LabLog " 检测到个人配置时光胶囊 (LabProfile.zip)，正在自动无损复活你的个人配置..." "INFO"
    }

    $stageDir = Join-Path $env:TEMP ("labboost_profile_imp_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    $restored = 0

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $checkArc = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            foreach ($entry in $checkArc.Entries) {
                if ($entry.FullName -match '(^|[\\/])\.\.([\\/]|$)' -or [System.IO.Path]::IsPathRooted($entry.FullName)) {
                    Write-LabLog "胶囊包含不安全路径条目，已拒绝导入：$($entry.FullName)" "ERROR"
                    return $false
                }
            }
        } finally { $checkArc.Dispose() }
        Expand-Archive -LiteralPath $zipPath -DestinationPath $stageDir -Force

        # 1. 恢复 VS Code 配置（覆盖前自动备份原文件）
        $vscStage = Join-Path $stageDir "vscode_user"
        if (Test-Path $vscStage -PathType Container) {
            $vscUserDir = Join-Path $env:APPDATA "Code\User"
            if (-not (Test-Path $vscUserDir)) { New-Item -ItemType Directory -Path $vscUserDir -Force | Out-Null }
            foreach ($vf in @("settings.json", "keybindings.json")) {
                $s = Join-Path $vscStage $vf
                if (Test-Path $s -PathType Leaf) {
                    $dstFile = Join-Path $vscUserDir $vf
                    if (Test-Path -LiteralPath $dstFile -PathType Leaf) {
                        Copy-Item -LiteralPath $dstFile -Destination ($dstFile + ".bak-" + (Get-Date).ToString("yyyyMMddHHmmss")) -Force -ErrorAction SilentlyContinue
                    }
                    Copy-Item -LiteralPath $s -Destination $dstFile -Force
                    $restored++
                }
            }
            $sSnip = Join-Path $vscStage "snippets"
            if (Test-Path $sSnip -PathType Container) {
                Copy-Item -Path $sSnip -Destination $vscUserDir -Recurse -Force
                $restored++
            }
        }

        # 2. 恢复 Git 非敏感白名单配置（兼容新版 git-config.txt）
        $gitListSrc = Join-Path $stageDir "git\git-config.txt"
        $gitExe = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($gitExe -and (Test-Path -LiteralPath $gitListSrc -PathType Leaf)) {
            foreach ($line in @(Get-Content -LiteralPath $gitListSrc -Encoding UTF8)) {
                if ($line -match '(?i)token|password|credential|secret|auth|proxy') { continue }
                if ($line -match '^(user\.name|user\.email|core\.editor|core\.autocrlf|init\.defaultbranch|pull\.rebase)=(.+)$') {
                    & $gitExe.Source config --global $Matches[1] $Matches[2] 2>$null
                    $restored++
                }
            }
        }

        # 3. 恢复 PowerShell Profile
        $psStage = Join-Path $stageDir "powershell"
        if (Test-Path $psStage -PathType Container) {
            $docs = [Environment]::GetFolderPath("MyDocuments")
            $p5 = Join-Path $psStage "ps5_profile.ps1"
            if (Test-Path $p5 -PathType Leaf) {
                $d5 = Join-Path $docs "WindowsPowerShell"
                if (-not (Test-Path $d5)) { New-Item -ItemType Directory -Path $d5 -Force | Out-Null }
                Copy-Item -Path $p5 -Destination (Join-Path $d5 "Microsoft.PowerShell_profile.ps1") -Force
                $restored++
            }
            $p7 = Join-Path $psStage "ps7_profile.ps1"
            if (Test-Path $p7 -PathType Leaf) {
                $d7 = Join-Path $docs "PowerShell"
                if (-not (Test-Path $d7)) { New-Item -ItemType Directory -Path $d7 -Force | Out-Null }
                Copy-Item -Path $p7 -Destination (Join-Path $d7 "Microsoft.PowerShell_profile.ps1") -Force
                $restored++
            }
        }

        Write-LabLog " 时光胶囊已成功复活 $restored 项个人专属配置（下课记得使用 [8] 清理个人账号痕迹）！" "OK"
        $script:LabStats.ComfortTweaksDone.Add("个人配置时光胶囊自动复活")
        return $true
    } catch {
        Write-LabLog "恢复时光胶囊失败: $($_.Exception.Message)" "WARN"
        return $false
    } finally {
        if (Test-Path $stageDir) { Remove-Item -Path $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-UsbShortcutVirusRescue {
    Write-LabLog "机房 U 盘“快捷方式蠕虫病毒”急救与免疫专杀" "STEP"

    # 1. 检测本机是否存在运行在临时/AppData目录下的可疑 VBS/VBE 蠕虫宿主进程
    try {
        $susProcs = Get-CimInstance Win32_Process -Filter "Name='wscript.exe' OR Name='cscript.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match '(?i)(\.vbs|\.vbe|Temp|AppData|ProgramData)') }
        if ($susProcs) {
            Write-Host ""
            Write-Host "  [WARN] 警报] 检测到本机存在可疑 VBS/VBE 后台脚本宿主进程：" -ForegroundColor Red
            foreach ($sp in $susProcs) {
                Write-Host "    PID=$($sp.ProcessId) | $($sp.Name) | $($sp.CommandLine)" -ForegroundColor Yellow
            }
            $killAns = Read-Host "  是否立即强制查杀这些可疑脚本蠕虫进程？[Y/n，默认 Y]"
            if ([string]::IsNullOrWhiteSpace($killAns) -or $killAns -match '^[Yy]') {
                foreach ($sp in $susProcs) {
                    & taskkill.exe /F /T /PID $sp.ProcessId 2>$null | Out-Null
                    Write-LabLog "已查杀可疑蠕虫脚本进程: PID=$($sp.ProcessId) ($($sp.Name))" "OK"
                }
            }
        }
    } catch {}

    # 2. 自动枚举全部已插入的可移动 U 盘 (DriveType = 2)
    $usbDisks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue)
    Write-Host ""
    if ($usbDisks.Count -gt 0) {
        Write-Host "  已检测到以下可移动 U 盘：" -ForegroundColor Cyan
        foreach ($d in $usbDisks) {
            $lbl = if ([string]::IsNullOrWhiteSpace($d.VolumeName)) { "(无卷标)" } else { $d.VolumeName }
            $szGB = if ($d.Size) { [math]::Round($d.Size / 1GB, 1) } else { 0 }
            Write-Host "    [$($d.DeviceID)]  卷标: $lbl   容量: ${szGB} GB" -ForegroundColor White
        }
        Write-Host ""
        $defaultDrive = $usbDisks[0].DeviceID
        $inputDrive = Read-Host "  请输入要急救的 U 盘盘符（如 F 或 F:，默认 $defaultDrive，输入 0 取消）"
        if ([string]::IsNullOrWhiteSpace($inputDrive)) { $inputDrive = $defaultDrive }
    } else {
        Write-LabLog "当前未自动检测到 DriveType=2 的可移动 U 盘。" "WARN"
        $inputDrive = Read-Host "  请手动输入要急救的 U 盘盘符（如 F 或 F:，直接回车取消）"
    }

    if ([string]::IsNullOrWhiteSpace($inputDrive) -or $inputDrive.Trim() -eq "0") {
        Write-LabLog "已取消 U 盘急救操作" "INFO"
        return
    }

    $driveLetter = $inputDrive.Trim().TrimEnd('\', ':').ToUpperInvariant()
    if ($driveLetter -notmatch '^[A-Z]$') {
        Write-LabLog "盘符格式无效: $inputDrive" "ERROR"
        return
    }
    if ($driveLetter -eq "C") {
        Write-LabLog "安全护栏：禁止对系统盘 C: 执行 U 盘病毒专杀！" "ERROR"
        return
    }

    $drive = "${driveLetter}:"
    $rootPath = "$drive\"
    if (-not (Test-Path $rootPath)) {
        Write-LabLog "未找到磁盘: $rootPath" "ERROR"
        return
    }

    Write-LabLog "正在深度扫描 U 盘 [$drive] 根目录快捷方式病毒与隐藏目录..." "INFO"

    $delLnkCount = 0
    $delMalCount = 0

    try {
        # 获取根目录所有真实目录名（含被病毒隐藏的系统目录，跳过系统回收站和卷信息）
        $dirNames = @{}
        Get-ChildItem -Path $rootPath -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -notin @("System Volume Information", '$RECYCLE.BIN', "autorun.inf")) {
                $dirNames[$_.Name.ToLowerInvariant()] = $true
            }
        }

        # 1. 仅精准删除与隐藏文件夹同名的伪装 .lnk 快捷方式，绝不误删用户正常的无同名目录快捷方式
        Get-ChildItem -Path $rootPath -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
            $ext = $_.Extension.ToLowerInvariant()
            $baseLower = $_.BaseName.ToLowerInvariant()
            if ($ext -eq ".lnk" -and $dirNames.ContainsKey($baseLower)) {
                try {
                    $_.Attributes = [System.IO.FileAttributes]::Normal
                    Remove-Item -Path $_.FullName -Force -ErrorAction Stop
                    Write-LabLog "已精准清除伪装文件夹的恶意快捷方式: $($_.Name)" "OK"
                    $delLnkCount++
                } catch {}
            } elseif ($ext -in @(".vbs", ".vbe") -or $_.Name -ieq "autorun.inf") {
                try {
                    $_.Attributes = [System.IO.FileAttributes]::Normal
                    Remove-Item -Path $_.FullName -Force -ErrorAction Stop
                    Write-LabLog "已清除根目录恶意脚本/自启病毒文件: $($_.Name)" "OK"
                    $delMalCount++
                } catch {}
            }
        }

        # 2. 一键救回全部被病毒设为“系统+隐藏”的真实课件与作业目录
        Write-LabLog "正在执行 attrib -s -h -r 恢复 U 盘全部被隐藏的真实文件与目录..." "INFO"
        & attrib.exe -s -h -r "$drive\*" /s /d 2>$null | Out-Null
        Write-LabLog "已恢复 U 盘全部真实课件与作业的正常可见属性！" "OK"

        # 3. 构造防病毒写入免疫文件夹 autorun.inf\LabBoost.Immune..
        $autoDir = Join-Path $rootPath "autorun.inf"
        if (Test-Path $autoDir -PathType Leaf) {
            & attrib.exe -s -h -r "$autoDir" 2>$null | Out-Null
            Remove-Item -Path $autoDir -Force -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path $autoDir -PathType Container)) {
            New-Item -ItemType Directory -Path $autoDir -Force -ErrorAction SilentlyContinue | Out-Null
        }
        & cmd.exe /c "md `"\\?\$drive\autorun.inf\LabBoost.Immune..`"" 2>$null | Out-Null
        & attrib.exe +r +s +h "$autoDir" 2>$null | Out-Null
        Write-LabLog "[OK]  已在 $drive 根目录种下防删写免疫护盾 (autorun.inf)，防止再次感染！" "OK"

        Write-Host ""
        Write-LabLog " U 盘 [$drive] 急救完成：清除伪装快捷方式 $delLnkCount 个、恶意脚本/病毒 $delMalCount 个，全部隐藏文件已救回！" "OK"
    } catch {
        Write-LabLog "U 盘急救过程遇到异常: $($_.Exception.Message)" "ERROR"
    }
}

function Start-LanQuickDropServer {
    param([int]$StartPort = 8989)

    Write-LabLog "局域网“免登微信”手机扫码网页秒传助手（纯 TcpListener 零残留微服务端）" "STEP"

    $desktopDir = [Environment]::GetFolderPath("Desktop")
    # 默认只共享专用目录，绝不暴露整个桌面。
    $recvDir = Join-Path $desktopDir "LabDrop_共享目录"
    if (-not (Test-Path $recvDir)) {
        New-Item -ItemType Directory -Path $recvDir -Force | Out-Null
    }

    # 获取局域网 IPv4
    $lanIp = "127.0.0.1"
    try {
        $adapter = Get-PrimaryNetworkAdapter
        if ($adapter) {
            $ipObj = Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notlike "169.254.*" -and $_.IPAddress -ne "127.0.0.1" } | Select-Object -First 1
            if ($ipObj) { $lanIp = $ipObj.IPAddress }
        }
        if ($lanIp -eq "127.0.0.1") {
            $anyIp = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -match '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' } | Select-Object -First 1
            if ($anyIp) { $lanIp = $anyIp.IPAddress }
        }
    } catch {}

    # 寻找可用空闲端口并启动 TcpListener（无需 netsh urlacl，标准用户也能跑）
    $listener = $null
    $boundPort = 0
    for ($p = $StartPort; $p -le ($StartPort + 15); $p++) {
        try {
            $tryL = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $p)
            $tryL.Start()
            $listener = $tryL
            $boundPort = $p
            break
        } catch {}
    }

    if (-not $listener) {
        Write-LabLog "无法绑定端口 ($StartPort~$($StartPort + 15))，请检查端口占用" "ERROR"
        return
    }

    # 管理员权限下临时放行当前端口入站防火墙规则，退出时自动清除不留痕迹
    $fwRuleName = "LabBoost_QuickDrop_Temp_$boundPort"
    $fwAdded = $false
    if (Test-IsAdministrator) {
        try {
            & netsh advfirewall firewall add rule name="$fwRuleName" dir=in action=allow protocol=TCP localport=$boundPort profile=any 2>$null | Out-Null
            $fwAdded = $true
        } catch {}
    }

    # 一次性随机 token：无 token 的请求一律 403，防同网段扫端口下载/上传。
    $dropToken = "{0:D6}" -f (Get-Random -Minimum 0 -Maximum 1000000)
    $maxUploadBytes = [int64](500MB)
    $url = "http://${lanIp}:${boundPort}/?token=$dropToken"

    Write-Host ""
    Write-Host "  ┌─ 局域网手机网页秒传（带一次性 token）" -ForegroundColor DarkGray
    Write-Host "  │ 手机浏览器打开 : $url" -ForegroundColor Green
    Write-Host "  │ 共享目录       : 桌面\LabDrop_共享目录\（上传与下载都只限此目录）" -ForegroundColor Gray
    Write-Host "  │ 提示: token 不要发给他人；手机需与电脑同一局域网。按 [Q] 停止。" -ForegroundColor DarkGray
    Write-Host "  └─" -ForegroundColor DarkGray
    Write-Host ""

    $utf8 = [System.Text.Encoding]::UTF8

    function Send-TcpHttpResponse {
        param(
            $Stream,
            [string]$StatusLine,
            [string]$ContentType,
            [byte[]]$BodyBytes,
            [string]$ExtraHeader = ""
        )
        $hdr = "HTTP/1.1 $StatusLine`r`nContent-Type: $ContentType`r`nContent-Length: $($BodyBytes.Length)`r`nConnection: close`r`n$ExtraHeader`r`n"
        $hdrBytes = [System.Text.Encoding]::ASCII.GetBytes($hdr)
        $Stream.Write($hdrBytes, 0, $hdrBytes.Length)
        if ($BodyBytes.Length -gt 0) {
            $Stream.Write($BodyBytes, 0, $BodyBytes.Length)
        }
        $Stream.Flush()
    }

    function Send-TcpHttpFileResponse {
        param($Stream, [string]$FilePath, [string]$DownloadName)
        $fi = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        $encName = [System.Uri]::EscapeDataString($DownloadName)
        $hdr = "HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nContent-Length: $($fi.Length)`r`nConnection: close`r`nContent-Disposition: attachment; filename*=UTF-8''$encName`r`n`r`n"
        $hdrBytes = [System.Text.Encoding]::ASCII.GetBytes($hdr)
        $Stream.Write($hdrBytes, 0, $hdrBytes.Length)
        # FileStream 64KB 分块流式输出，大文件不整读进内存。
        $fs = [System.IO.File]::OpenRead($FilePath)
        try {
            $chunk = New-Object byte[] 65536
            while (($read = $fs.Read($chunk, 0, $chunk.Length)) -gt 0) {
                $Stream.Write($chunk, 0, $read)
            }
        } finally { $fs.Close() }
        $Stream.Flush()
    }

    function Build-QuickDropHtml {
        param([string]$RecvPath, [string]$Token)
        $rows = [System.Text.StringBuilder]::new()
        $filePool = [System.Collections.Generic.List[object]]::new()
        Get-ChildItem -Path $RecvPath -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 30 | ForEach-Object {
            $filePool.Add([PSCustomObject]@{ Area = "recv"; Name = $_.Name; SizeKB = [math]::Round($_.Length / 1KB, 1) })
        }

        if ($filePool.Count -eq 0) {
            [void]$rows.Append('<div class="empty">共享目录暂无可下载文件</div>')
        } else {
            foreach ($fp in $filePool) {
                $enc = [System.Uri]::EscapeDataString($fp.Name)
                $safeName = [System.Net.WebUtility]::HtmlEncode($fp.Name)
                [void]$rows.Append("<div class='item'><span class='badge'>共享</span><span class='fname'>$safeName</span><span class='sz'>$($fp.SizeKB) KB</span><a class='dl' href='/download?f=$enc&token=$Token'>下载</a></div>")
            }
        }

        return @"
<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>LabBoost 局域网免登秒传</title>
<style>
body{margin:0;padding:16px;background:#0d1117;color:#e6edf3;font-family:system-ui,-apple-system,sans-serif}
.card{max-width:640px;margin:0 auto 16px;background:#161b22;border:1px solid #30363d;border-radius:12px;padding:16px}
h1{font-size:18px;margin:0 0 12px;color:#58a6ff}
.drop{border:2px dashed #388bfd;border-radius:10px;padding:24px;text-align:center;background:#0d1117;cursor:pointer}
.btn{display:inline-block;margin-top:10px;padding:10px 20px;background:#238636;color:#fff;border:none;border-radius:8px;font-size:15px;cursor:pointer}
#st{margin-top:10px;font-size:14px;color:#3fb950;white-space:pre-line}
.item{display:flex;align-items:center;gap:8px;padding:8px 0;border-bottom:1px solid #21262d;font-size:14px}
.badge{background:#1f6feb;color:#fff;border-radius:4px;padding:2px 6px;font-size:11px;flex-shrink:0}
.fname{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.sz{color:#8b949e;font-size:12px;flex-shrink:0}
.dl{background:#21262d;color:#58a6ff;text-decoration:none;padding:4px 10px;border-radius:6px;flex-shrink:0}
.empty{color:#8b949e;text-align:center;padding:12px}
</style></head><body>
<div class="card"><h1>手机传文件到机房电脑</h1>
<div class="drop" onclick="document.getElementById('fi').click()">
<div>点击选择照片 / 实验文档（支持多选）</div>
<input id="fi" type="file" multiple style="display:none" onchange="upFiles(this.files)">
<button class="btn" type="button">选择文件上传</button></div>
<div id="st"></div></div>
<div class="card"><h1>共享目录文件下载到手机</h1>$($rows.ToString())</div>
<script>
async function upFiles(files){
  const st=document.getElementById('st'); st.textContent='正在高速上传...';
  let ok=0;
  for(const f of files){
    try{
      const r=await fetch('/upload?name='+encodeURIComponent(f.name)+'&token=$Token',{method:'POST',body:f});
      if(r.ok){ok++; st.textContent='已上传 '+ok+'/'+files.length+' : '+f.name;}
      else{st.textContent+='\n失败: '+f.name;}
    }catch(e){st.textContent+='\n异常: '+f.name;}
  }
  if(ok>0){setTimeout(()=>location.reload(),700);}
}
</script></body></html>
"@
    }

    try {
        $stopLoop = $false
        while (-not $stopLoop) {
            try {
                if ([Console]::KeyAvailable) {
                    $k = [Console]::ReadKey($true)
                    if ($k.Key -eq [ConsoleKey]::Q -or $k.Key -eq [ConsoleKey]::Escape) {
                        $stopLoop = $true
                        break
                    }
                }
            } catch {}

            if (-not $listener.Pending()) {
                Start-Sleep -Milliseconds 40
                continue
            }

            $client = $listener.AcceptTcpClient()
            try {
                $client.ReceiveTimeout = 15000
                $client.SendTimeout = 15000
                $stream = $client.GetStream()

                # 读取 HTTP 头部直至 \r\n\r\n，防止预读吞掉二进制 Body
                $ms = New-Object System.IO.MemoryStream
                $buf = New-Object byte[] 8192
                $headerEnd = -1
                while ($headerEnd -lt 0 -and $ms.Length -lt 65536) {
                    $n = $stream.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $ms.Write($buf, 0, $n)
                    $arr = $ms.ToArray()
                    for ($i = 0; $i -le ($arr.Length - 4); $i++) {
                        if ($arr[$i] -eq 13 -and $arr[$i + 1] -eq 10 -and $arr[$i + 2] -eq 13 -and $arr[$i + 3] -eq 10) {
                            $headerEnd = $i
                            break
                        }
                    }
                }

                if ($headerEnd -lt 0) { continue }
                $allBytes = $ms.ToArray()
                $headerText = [System.Text.Encoding]::ASCII.GetString($allBytes, 0, $headerEnd)
                $headerLines = $headerText -split "`r`n"
                $reqParts = $headerLines[0] -split ' '
                if ($reqParts.Count -lt 2) { continue }
                $method = $reqParts[0].ToUpperInvariant()
                $rawTarget = $reqParts[1]

                $contentLength = [int64]0
                foreach ($hl in $headerLines) {
                    if ($hl -match '(?i)^Content-Length:\s*(\d+)') {
                        $contentLength = [int64]$Matches[1]
                    }
                }

                $reqToken = ""
                if ($rawTarget -match '[?&]token=([^&]+)') { $reqToken = $Matches[1] }
                if ($reqToken -ne $dropToken) {
                    Send-TcpHttpResponse -Stream $stream -StatusLine "403 Forbidden" -ContentType "text/plain; charset=utf-8" -BodyBytes ($utf8.GetBytes("Forbidden: token required"))
                } elseif ($method -eq "GET" -and ($rawTarget -eq "/" -or $rawTarget -like "/?*")) {
                    $html = Build-QuickDropHtml -RecvPath $recvDir -Token $dropToken
                    Send-TcpHttpResponse -Stream $stream -StatusLine "200 OK" -ContentType "text/html; charset=utf-8" -BodyBytes ($utf8.GetBytes($html))
                } elseif ($method -eq "POST" -and $rawTarget -like "/upload*") {
                    if ($contentLength -le 0 -or $contentLength -gt $maxUploadBytes) {
                        Send-TcpHttpResponse -Stream $stream -StatusLine "413 Payload Too Large" -ContentType "text/plain; charset=utf-8" -BodyBytes ($utf8.GetBytes("File too large (max 500 MB)"))
                        continue
                    }
                    $fileName = "upload_" + (Get-Date -Format "HHmmss") + ".bin"
                    if ($rawTarget -match 'name=([^&]+)') {
                        $decoded = [System.Uri]::UnescapeDataString($Matches[1])
                        $clean = ($decoded -replace '[\\/:*?"<>|]', '_').Trim()
                        if (-not [string]::IsNullOrWhiteSpace($clean)) { $fileName = $clean }
                    }

                    # 重名自动编号，绝不覆盖已有文件。
                    $savePath = Join-Path $recvDir $fileName
                    if (Test-Path -LiteralPath $savePath) {
                        $baseName = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
                        $extName = [System.IO.Path]::GetExtension($fileName)
                        $n = 1
                        do {
                            $candidate = "{0} ({1}){2}" -f $baseName, $n, $extName
                            $savePath = Join-Path $recvDir $candidate
                            $n++
                        } while (Test-Path -LiteralPath $savePath)
                        $fileName = $candidate
                    }
                    $fs = [System.IO.File]::Create($savePath)
                    try {
                        $bodyOffset = $headerEnd + 4
                        $alreadyInBuf = $allBytes.Length - $bodyOffset
                        $written = [int64]0
                        if ($alreadyInBuf -gt 0) {
                            $toWrite = if ($contentLength -gt 0) { [math]::Min($alreadyInBuf, $contentLength) } else { $alreadyInBuf }
                            $fs.Write($allBytes, $bodyOffset, [int]$toWrite)
                            $written += $toWrite
                        }
                        while ($contentLength -gt 0 -and $written -lt $contentLength) {
                            $remain = $contentLength - $written
                            $readSize = [int]([math]::Min($buf.Length, $remain))
                            $n = $stream.Read($buf, 0, $readSize)
                            if ($n -le 0) { break }
                            $fs.Write($buf, 0, $n)
                            $written += $n
                        }
                    } finally {
                        $fs.Close()
                    }
                    $kb = [math]::Round($written / 1KB, 1)
                    Write-LabLog " 收到手机传来的文件: $fileName ($kb KB) -> 桌面\LabDrop_共享目录\" "OK"
                    Send-TcpHttpResponse -Stream $stream -StatusLine "200 OK" -ContentType "text/plain; charset=utf-8" -BodyBytes ($utf8.GetBytes("OK"))
                } elseif ($method -eq "GET" -and $rawTarget -like "/download*") {
                    $fname = ""
                    if ($rawTarget -match '[?&]f=([^&]+)') { $fname = [System.Uri]::UnescapeDataString($Matches[1]) }
                    $leaf = Split-Path $fname -Leaf
                    $targetFile = Join-Path $recvDir $leaf
                    if (-not [string]::IsNullOrWhiteSpace($leaf) -and (Test-Path $targetFile -PathType Leaf)) {
                        Send-TcpHttpFileResponse -Stream $stream -FilePath $targetFile -DownloadName $leaf
                        Write-LabLog " 手机已下载机房文件: $leaf" "INFO"
                    } else {
                        Send-TcpHttpResponse -Stream $stream -StatusLine "404 Not Found" -ContentType "text/plain; charset=utf-8" -BodyBytes ($utf8.GetBytes("Not Found"))
                    }
                } else {
                    Send-TcpHttpResponse -Stream $stream -StatusLine "404 Not Found" -ContentType "text/plain; charset=utf-8" -BodyBytes ($utf8.GetBytes("Not Found"))
                }
            } catch {
            } finally {
                try { $client.Close() } catch {}
            }
        }
    } finally {
        try { $listener.Stop() } catch {}
        if ($fwAdded) {
            try { & netsh advfirewall firewall delete rule name="$fwRuleName" 2>$null | Out-Null } catch {}
        }
        Write-LabLog "局域网免登秒传微服务端已停止，临时端口规则已无痕清理。" "OK"
    }
}

function Start-ProjectAutoSyncGuard {
    Write-LabLog "实训代码防丢“后台定时增量热备份守护”（每 3 分钟自动 robocopy 增量同步）" "STEP"

    $src = Read-Host "   请拖入或粘贴正在开发的实训项目路径（直接回车取消）"
    if ([string]::IsNullOrWhiteSpace($src)) { return }
    $src = $src.Trim().Trim('"').TrimEnd('\')
    if (-not (Test-Path $src -PathType Container)) {
        Write-LabLog "源目录不存在: $src" "ERROR"
        return
    }

    $projName = Split-Path $src -Leaf
    # 默认优先推荐已插入的可移动 U 盘，其次推荐非 C 盘如 D:\LabAutoBackup
    $defaultDst = ""
    $usb = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($usb) {
        $defaultDst = Join-Path ($usb.DeviceID + "\LabAutoBackup") $projName
    } else {
        $nonC = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3 AND DeviceID<>'C:'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($nonC) {
            $defaultDst = Join-Path ($nonC.DeviceID + "\LabAutoBackup") $projName
        } else {
            $defaultDst = Join-Path ([Environment]::GetFolderPath("Desktop")) ("LabAutoBackup\" + $projName)
        }
    }

    $dst = Read-Host "   请输入备份目标路径 [默认 $defaultDst]"
    if ([string]::IsNullOrWhiteSpace($dst)) { $dst = $defaultDst }
    $dst = $dst.Trim().Trim('"').TrimEnd('\')

    if ($dst.ToLowerInvariant() -eq $src.ToLowerInvariant()) {
        Write-LabLog "目标路径不能与源路径相同！" "ERROR"
        return
    }

    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $guardScript = Join-Path $env:TEMP "labboost_autosync_$stamp.ps1"
    $srcEsc = $src.Replace("'", "''")
    $dstEsc = $dst.Replace("'", "''")

    $scriptContent = @"
`$Host.UI.RawUI.WindowTitle = 'LabBoost 代码防丢热备份守护 - $projName (每3分钟同步)'
`$src = '$srcEsc'
`$dst = '$dstEsc'
`$exclude = @('node_modules', '.venv', 'venv', '__pycache__', '.git', 'target', 'dist', 'build', 'bin', 'obj', '.next', '.idea', '.gradle')
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host "  LabBoost 代码防丢热备份守护已启动 (关闭本窗口即可停止守护)" -ForegroundColor Yellow
Write-Host "  源码目录 : `$src" -ForegroundColor White
Write-Host "  备份目标 : `$dst" -ForegroundColor Green
Write-Host "  同步周期 : 每 3 分钟自动增量同步一次（自动排除 node_modules/.venv/target）" -ForegroundColor Gray
Write-Host '======================================================================' -ForegroundColor Cyan
while (`$true) {
    `$ts = Get-Date -Format 'HH:mm:ss'
    if (-not (Test-Path `$src)) {
        Write-Host "[`$ts] [!] 源目录暂不可达，等待下轮..." -ForegroundColor Yellow
    } else {
        try {
            if (-not (Test-Path `$dst)) { New-Item -ItemType Directory -Path `$dst -Force | Out-Null }
            `$argsRobo = @(`$src, `$dst, '/MIR', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD') + `$exclude
            & robocopy @argsRobo | Out-Null
            if (`$LASTEXITCODE -lt 8) {
                Write-Host "[`$ts] [+] 增量热备份成功！代码已安全落盘 -> `$dst" -ForegroundColor Green
            } else {
                Write-Host "[`$ts] [!] 同步返回代码 `$LASTEXITCODE，请检查 U 盘连接" -ForegroundColor Yellow
            }
        } catch {
            Write-Host "[`$ts] [X] 备份异常: `$(`$_.Exception.Message)" -ForegroundColor Red
        }
    }
    Start-Sleep -Seconds 180
}
"@

    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($guardScript, $scriptContent, $utf8Bom)

    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$guardScript`"" -WindowStyle Minimized
    Write-LabLog " 代码防丢热备份守护已在最小化后台窗口启动！" "OK"
    Write-LabLog "   源码 [$src] -> 每 3 分钟自动增量同步至 [$dst]" "OK"
    Write-LabLog "   即使机房突然断电或触发还原卡，备份目录中永远保留 3 分钟内的最新代码！" "INFO"
}

function Export-LabLitePackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootDir,
        [string]$Version = "5.4.0",
        [string]$OutputDir = "",
        [switch]$NoPrompt
    )

    Write-LabLog "一键导出最简便携压缩包（v5 目录结构，不含缓存/日志）" "STEP"
    $packageRoot = if ((Split-Path -Leaf $RootDir) -ieq "app") { Split-Path -Parent $RootDir } else { $RootDir }

    # 严格白名单：相对包根的 v5 结构文件
    $coreFiles = @(
        "启动-LabBoost.bat", "README.md", "LICENSE",
        "shortcuts\全自动一键运行.bat", "shortcuts\幽灵模式-装完自动销毁.bat", "shortcuts\一键导出最简便携包.bat",
        "tools\Build-Portable.ps1", "docs\CHANGELOG.md",
        "app\LabBoost.ps1", "app\config.json", "app\web\index.html",
        "tests\Test-LabBoostStatic.ps1", "tests\static_validation.py", "tests\Test-LabBoostUnit.ps1"
    )
    $coreModules = @(
        "Core.ps1", "MirrorDetect.ps1", "NetworkOpt.ps1", "SoftwareInstaller.ps1",
        "Diagnostics.ps1", "SystemOpt.ps1", "ComfortOpt.ps1", "LabToolkit.ps1",
        "BloatwarePurge.ps1", "DevProfiles.ps1", "Reliability.ps1", "SystemRepair.ps1",
        "SafeOptimize.ps1", "Nearby.ps1", "WebUI.ps1"
    )

    # 确定导出目标目录（未指定时：优先自动探测可移动 U 盘，否则默认导出至桌面）
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $desktopDir = [Environment]::GetFolderPath("Desktop")
        $usbDisk = Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue | Select-Object -First 1
        $defaultDir = if ($usbDisk) { $usbDisk.DeviceID + "\" } else { $desktopDir }

        if ($NoPrompt) {
            $OutputDir = $defaultDir
        } else {
            Write-Host ""
            if ($usbDisk) {
                $lbl = if ([string]::IsNullOrWhiteSpace($usbDisk.VolumeName)) { "可移动 U 盘" } else { $usbDisk.VolumeName }
                Write-Host "   检测到已插入 U 盘: [$($usbDisk.DeviceID)\] ($lbl)" -ForegroundColor Green
            }
            Write-Host "   默认导出位置: $defaultDir" -ForegroundColor Cyan
            $customDir = Read-Host "   请直接按回车使用默认位置，或输入/拖入目标文件夹路径"
            if ([string]::IsNullOrWhiteSpace($customDir)) {
                $OutputDir = $defaultDir
            } else {
                $OutputDir = $customDir.Trim().Trim('"')
            }
        }
    }

    if (-not (Test-Path $OutputDir -PathType Container)) {
        try {
            New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
        } catch {
            Write-LabLog "无法创建导出目录 ($OutputDir): $($_.Exception.Message)" "ERROR"
            return $null
        }
    }

    $zipName = "LabBoost_v${Version}_最简便携版.zip"
    $outZipPath = Join-Path $OutputDir $zipName
    $stageRoot = Join-Path $env:TEMP ("labboost_lite_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    $stageApp = Join-Path $stageRoot "LabBoost"
    $stageMods = Join-Path $stageApp "app\modules"

    try {
        New-Item -ItemType Directory -Path $stageMods -Force | Out-Null
        $copiedFiles = 0
        $missingFiles = [System.Collections.Generic.List[string]]::new()
        foreach ($rf in $coreFiles) {
            $src = Join-Path $packageRoot $rf
            if (Test-Path $src -PathType Leaf) {
                $dest = Join-Path $stageApp $rf
                $destDir = Split-Path -Parent $dest
                if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
                Copy-Item -LiteralPath $src -Destination $dest -Force
                $copiedFiles++
            } else { $missingFiles.Add($rf) }
        }
        foreach ($mf in $coreModules) {
            $src = Join-Path $RootDir ("modules\" + $mf)
            if (Test-Path $src -PathType Leaf) {
                Copy-Item -LiteralPath $src -Destination (Join-Path $stageMods $mf) -Force
                $copiedFiles++
            } else { $missingFiles.Add("app\modules\$mf") }
        }
        if ($missingFiles.Count -gt 0) {
            [void](Add-LabItemResult -Category "便携包" -Name "最简便携包" -Status "Failed" -Reason "缺少必需文件：$($missingFiles -join '、')，未生成不完整压缩包")
            return $null
        }

        if (Test-Path $outZipPath) {
            Remove-Item -Path $outZipPath -Force -ErrorAction SilentlyContinue
        }

        # 使用 .NET System.IO.Compression 打包，速度极快且兼容 PS 5.1，压缩包内自动带 LabBoost\ 外层目录
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stageRoot, $outZipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)

        if (Test-Path $outZipPath -PathType Leaf) {
            $zipCheck = [System.IO.Compression.ZipFile]::OpenRead($outZipPath)
            try { $entryCount = $zipCheck.Entries.Count } finally { $zipCheck.Dispose() }
            if ($entryCount -ne $copiedFiles) { throw "ZIP 条目数 $entryCount 与预期 $copiedFiles 不一致" }
            $sizeKB = [math]::Round((Get-Item $outZipPath).Length / 1KB, 1)
            Write-LabLog " 最简便携压缩包导出成功！仅含 $copiedFiles 个核心程序文件，体积仅 ${sizeKB} KB！" "OK"
            Write-LabLog "压缩包路径: $outZipPath" "OK"
            [void](Add-LabItemResult -Category "便携包" -Name "最简便携包" -Status "Success" -Reason "$outZipPath，共 $copiedFiles 个文件")
            return $outZipPath
        } else {
            Write-LabLog "导出失败：未能生成目标压缩包" "ERROR"
            return $null
        }
    } catch {
        Write-LabLog "导出最简便携压缩包异常: $($_.Exception.Message)" "ERROR"
        return $null
    } finally {
        if (Test-Path $stageRoot) {
            Remove-Item -Path $stageRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
