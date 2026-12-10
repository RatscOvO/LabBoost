# ==============================================================================
# LabBoost DevProfiles Module v4.3
# 分专业实训开发环境选装中心 (Python uv / Node22 / C++ w64devkit / Java21+Maven)
# + 全栈国内镜像一键大换源器 (PyPI/uv/Conda/npm/Maven/Go/Rust)
# ==============================================================================


function Get-LabRemoteChecksum {
    # 从官方 checksum/digest 文本中提取哈希；取不到返回空字符串，绝不编造。
    param([string[]]$Urls, [int]$HexLength = 64)
    foreach ($u in @($Urls)) {
        if ([string]::IsNullOrWhiteSpace($u)) { continue }
        try {
            $txt = Get-HttpText -Url $u -TimeoutSec 10
            if ($txt -and $txt -match ("([0-9a-fA-F]{" + $HexLength + "})")) { return $Matches[1].ToUpperInvariant() }
        } catch {}
    }
    return ""
}
function Get-LabDevExpectedSha256 {
    param($Config, [string]$Id, [string[]]$ChecksumUrls = @())
    $pinned = Get-LabComponentSha256 -Config $Config -Id $Id
    if ($pinned) { return $pinned }
    return (Get-LabRemoteChecksum -Urls $ChecksumUrls -HexLength 64)
}

function Set-LabEnvVarSafe {
    param(
        [string]$Name,
        [string]$Value
    )
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    try { [System.Environment]::SetEnvironmentVariable($Name, $Value, "Process") } catch {}
    $scopes = if (Test-IsAdministrator) { @("Machine", "User") } else { @("User") }
    foreach ($scope in $scopes) {
        try {
            [System.Environment]::SetEnvironmentVariable($Name, $Value, $scope)
            $verify = [System.Environment]::GetEnvironmentVariable($Name, $scope)
            if ($verify -eq $Value) {
                Write-LabLog "环境变量 $Name 已写入 $scope 并验证" "DEBUG"
                return $true
            }
        } catch {
            Write-LabLog "写入 $scope 环境变量 $Name 失败：$($_.Exception.Message)" "DEBUG"
        }
    }
    return $false
}

function Write-Utf8NoBomWithBackup {
    param(
        [string]$FilePath,
        [string]$Content
    )
    $parent = Split-Path $FilePath -Parent
    if ($parent -and -not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if ((Test-Path $FilePath) -and -not (Test-Path "$FilePath.labboost.bak")) {
        try { Copy-Item -Path $FilePath -Destination "$FilePath.labboost.bak" -Force } catch {}
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($FilePath, $Content, $utf8NoBom)
}

function Write-LabMavenAliyunSettings {
    param([string]$TargetPath)
    $xml = @"
<?xml version="1.0" encoding="UTF-8"?>
<settings xmlns="http://maven.apache.org/SETTINGS/1.0.0"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
          xsi:schemaLocation="http://maven.apache.org/SETTINGS/1.0.0 https://maven.apache.org/xsd/settings-1.0.0.xsd">
  <mirrors>
    <mirror>
      <id>aliyunmaven</id>
      <mirrorOf>*</mirrorOf>
      <name>阿里云公共仓库 (LabBoost)</name>
      <url>https://maven.aliyun.com/repository/public</url>
    </mirror>
  </mirrors>
</settings>
"@
    Write-Utf8NoBomWithBackup -FilePath $TargetPath -Content ($xml + "`r`n")
}

function Write-LabPythonMirrorsConfig {
    # 1. pip 清华源
    $pipIni = Join-Path $env:APPDATA "pip\pip.ini"
    $pipContent = @"
[global]
index-url = https://pypi.tuna.tsinghua.edu.cn/simple
trusted-host = pypi.tuna.tsinghua.edu.cn
timeout = 60
"@
    Write-Utf8NoBomWithBackup -FilePath $pipIni -Content ($pipContent + "`r`n")

    # 2. uv 清华源
    $uvToml = Join-Path $env:APPDATA "uv\uv.toml"
    $uvContent = @"
[[index]]
url = "https://pypi.tuna.tsinghua.edu.cn/simple"
default = true
"@
    Write-Utf8NoBomWithBackup -FilePath $uvToml -Content ($uvContent + "`r`n")
}

function Invoke-DevMirrorsAllInOne {
    Write-LabLog "全栈开发工具“国内镜像一键大换源器”（自动备份原配置，无损注入）" "STEP"

    $done = 0

    # 1. PyPI (pip & uv) -> 清华 TUNA
    try {
        Write-LabPythonMirrorsConfig
        Write-LabLog "[1/6] PyPI (pip & uv)  -> 清华大学 TUNA 镜像源已写入 (%APPDATA%\pip\pip.ini & uv\uv.toml)" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "PyPI/uv" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 PyPI 源失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "PyPI/uv" -Status "Failed" -Reason $_.Exception.Message) }

    # 2. Conda (.condarc) -> 清华 Anaconda + conda-forge
    try {
        $condarc = Join-Path $env:USERPROFILE ".condarc"
        $condaContent = @"
channels:
  - defaults
show_channel_urls: true
default_channels:
  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/main
  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/r
  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/msys2
custom_channels:
  conda-forge: https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud
  pytorch: https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud
"@
        Write-Utf8NoBomWithBackup -FilePath $condarc -Content ($condaContent + "`r`n")
        Write-LabLog "[2/6] Conda (.condarc) -> 清华大学 Anaconda & conda-forge 镜像已写入" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "Conda" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 Conda 源失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "Conda" -Status "Failed" -Reason $_.Exception.Message) }

    # 3. Node (npm / yarn / pnpm .npmrc) -> 阿里云 npmmirror
    try {
        $npmrc = Join-Path $env:USERPROFILE ".npmrc"
        $npmContent = @"
registry=https://registry.npmmirror.com/
disturl=https://npmmirror.com/dist
electron_mirror=https://npmmirror.com/mirrors/electron/
sass_binary_site=https://npmmirror.com/mirrors/node-sass/
"@
        Write-Utf8NoBomWithBackup -FilePath $npmrc -Content ($npmContent + "`r`n")
        Write-LabLog "[3/6] Node (npm/pnpm)  -> 阿里云 npmmirror 镜像已写入 (~/.npmrc)" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "npm/pnpm" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 npm 源失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "npm/pnpm" -Status "Failed" -Reason $_.Exception.Message) }

    # 4. Maven (~/.m2/settings.xml) -> 阿里云公共仓库
    try {
        $m2Settings = Join-Path $env:USERPROFILE ".m2\settings.xml"
        Write-LabMavenAliyunSettings -TargetPath $m2Settings
        Write-LabLog "[4/6] Java Maven       -> 阿里云公共仓库镜像已写入 (~/.m2/settings.xml)" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "Maven" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 Maven 源失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "Maven" -Status "Failed" -Reason $_.Exception.Message) }

    # 5. Go (GOPROXY) -> goproxy.cn
    try {
        [System.Environment]::SetEnvironmentVariable("GOPROXY", "https://goproxy.cn,direct", "User")
        $env:GOPROXY = "https://goproxy.cn,direct"
        Write-LabLog "[5/6] Go (GOPROXY)     -> 已设为 https://goproxy.cn,direct" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "Go" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 Go GOPROXY 失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "Go" -Status "Failed" -Reason $_.Exception.Message) }

    # 6. Rust Cargo (~/.cargo/config.toml) -> 字节跳动 rsproxy-sparse
    try {
        $cargoCfg = Join-Path $env:USERPROFILE ".cargo\config.toml"
        $cargoContent = @"
[source.crates-io]
replace-with = 'rsproxy-sparse'

[source.rsproxy-sparse]
registry = "sparse+https://rsproxy.cn/index/"

[registries.rsproxy]
index = "https://rsproxy.cn/crates.io-index"

[net]
git-fetch-with-cli = true
"@
        Write-Utf8NoBomWithBackup -FilePath $cargoCfg -Content ($cargoContent + "`r`n")
        Write-LabLog "[6/6] Rust Cargo       -> 字节跳动 rsproxy-sparse 稀疏高速索引已写入 (~/.cargo/config.toml)" "OK"
        $done++
        [void](Add-LabItemResult -Category "开发镜像源" -Name "Rust Cargo" -Status "Success" -Reason "配置文件已写入，原配置已备份")
    } catch { Write-LabLog "配置 Rust Cargo 源失败: $($_.Exception.Message)" "WARN"; [void](Add-LabItemResult -Category "开发镜像源" -Name "Rust Cargo" -Status "Failed" -Reason $_.Exception.Message) }

    if ($done -gt 0) {
        $script:LabStats.OptimizationsDone.Add("全栈开发国内镜像换源(${done}项)")
    }
    if ($done -eq 6) {
        Write-LabLog "全栈 6 大开发镜像源已全部就位（旧配置已备份）" "OK"
    } else {
        Write-LabLog "开发镜像换源完成 $done / 6 项，失败项见逐项报告" "WARN"
    }
    return [PSCustomObject]@{ Status = if ($done -eq 6) { "Success" } elseif ($done -gt 0) { "Partial" } else { "Failed" }; Reason = "开发镜像换源 $done / 6 项成功" }
}

function Install-DevProfilePythonUv {
    param(
        $Config,
        $MirrorContext,
        [string]$CacheDir
    )
    Write-LabLog "正在部署 [Python 极速开发包] : uv + uvx + 清华 PyPI 镜像" "STEP"

    $toolsDir = if ($Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $uvDir = Join-Path $toolsDir "uv"
    $uvExe = Join-Path $uvDir "uv.exe"
    $timeoutSec = if ($Config.settings.downloadTimeoutSec) { [int]$Config.settings.downloadTimeoutSec } else { 180 }
    $retryCount = if ($Config.settings.downloadRetryCount) { [int]$Config.settings.downloadRetryCount } else { 2 }

    $pkg = Join-Path $CacheDir "dev-uv-x64.zip"
    $rawUrl = "https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-pc-windows-msvc.zip"
    $urls = Expand-GitHubMirrorUrls -RawGitHubUrl $rawUrl -MirrorContext $MirrorContext
    $uvHash = Get-LabDevExpectedSha256 -Config $Config -Id "dev_uv" -ChecksumUrls @(Expand-GitHubMirrorUrls -RawGitHubUrl ($rawUrl + ".sha256") -MirrorContext $MirrorContext)
    if (-not $uvHash) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Python uv 开发包" -Status "Failed" -Reason "无法从官方 .sha256 取得校验哈希且未配置 componentSha256.dev_uv，拒绝下载执行（fail-closed）")
        return $false
    }
    $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName "Python uv 极速包管理器" -MinSizeBytes 5000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -ExpectedSha256 $uvHash
    if (-not $ok) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Python uv 开发包" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }

    try {
        $tmpDir = Join-Path $CacheDir "_tmp_uv"
        if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
        Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpDir

        if (-not (Test-Path $uvDir)) { New-Item -ItemType Directory -Path $uvDir -Force | Out-Null }
        Get-ChildItem -Path $tmpDir -Recurse -Filter "*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination (Join-Path $uvDir $_.Name) -Force
        }
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

        if (-not (Test-Path $uvExe)) { throw "解压后未找到 uv.exe" }
        Add-ToSystemPath $uvDir
        Update-SessionPath
        Write-LabPythonMirrorsConfig

        $ver = (& $uvExe --version 2>$null)
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace([string]$ver)) { throw "uv.exe --version 验证失败" }
        Write-LabLog "Python uv 部署成功 ($ver) 并已配置清华 PyPI 源" "OK"
        Write-LabLog "   极速实战提示：在终端直接运行 'uv python install 3.12' 或 'uv init' 即可 5 秒建好隔离环境！" "INFO"
        [void](Add-LabItemResult -Category "开发环境" -Name "Python uv 极速开发包" -Status "Success" -Reason "部署后已检测到目标文件/命令")
        return $true
    } catch {
        Write-LabLog "Python uv 部署失败: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "开发环境" -Name "Python uv 开发包" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }
}

function Install-DevProfileNodeLts {
    param(
        $Config,
        $MirrorContext,
        [string]$CacheDir
    )
    Write-LabLog "正在部署 [前端全栈实训包] : Node.js LTS v22 绿色版 + pnpm/corepack + 阿里云 npmmirror" "STEP"

    $toolsDir = if ($Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $nodeDir = Join-Path $toolsDir "nodejs"
    $nodeExe = Join-Path $nodeDir "node.exe"
    $timeoutSec = if ($Config.settings.downloadTimeoutSec) { [int]$Config.settings.downloadTimeoutSec } else { 180 }
    $retryCount = if ($Config.settings.downloadRetryCount) { [int]$Config.settings.downloadRetryCount } else { 2 }

    $urls = [System.Collections.Generic.List[string]]::new()
    $expectedNodeHash = ""
    foreach ($shaBase in @("https://nodejs.org/dist/latest-v22.x", "https://npmmirror.com/mirrors/node/latest-v22.x")) {
        try {
            $shaTxt = Get-HttpText -Url "$shaBase/SHASUMS256.txt" -TimeoutSec 10
            if ($shaTxt -and $shaTxt -match '([0-9a-fA-F]{64})\s+node-(v22\.\d+\.\d+)-win-x64\.zip') {
                $expectedNodeHash = $Matches[1]
                $ver = $Matches[2]
                $urls.Add("https://npmmirror.com/mirrors/node/latest-v22.x/node-$ver-win-x64.zip")
                $urls.Add("https://nodejs.org/dist/latest-v22.x/node-$ver-win-x64.zip")
                break
            }
        } catch {}
    }
    if (-not $expectedNodeHash) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Node.js LTS v22 开发包" -Status "Failed" -Reason "无法取得官方 SHASUMS256 校验哈希，拒绝下载执行（fail-closed）")
        return $false
    }

    $pkg = Join-Path $CacheDir "dev-node-v22-win-x64.zip"
    $ok = Invoke-LabDownload -Urls $urls.ToArray() -OutFile $pkg -DisplayName "Node.js LTS v22 (x64)" -MinSizeBytes 15000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -ExpectedSha256 $expectedNodeHash
    if (-not $ok) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Node.js LTS v22 开发包" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }

    try {
        $tmpDir = Join-Path $CacheDir "_tmp_node22"
        if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
        Expand-LabArchive -ArchivePath $pkg -DestinationPath $tmpDir

        $foundNode = Get-ChildItem -Path $tmpDir -Recurse -Filter "node.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $foundNode) { throw "解压后未找到 node.exe" }

        if (Test-Path $nodeDir) { Remove-Item $nodeDir -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Path $nodeDir -Force | Out-Null
        Copy-Item -Path (Join-Path $foundNode.DirectoryName "*") -Destination $nodeDir -Recurse -Force
        Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

        Add-ToSystemPath $nodeDir
        Update-SessionPath

        $npmCmd = Join-Path $nodeDir "npm.cmd"
        $corepackCmd = Join-Path $nodeDir "corepack.cmd"
        if (Test-Path $npmCmd) {
            & $npmCmd config set registry https://registry.npmmirror.com 2>$null | Out-Null
        }
        if (Test-Path $corepackCmd) {
            & $corepackCmd enable 2>$null | Out-Null
        }
        $npmrc = Join-Path $env:USERPROFILE ".npmrc"
        if (-not (Test-Path $npmrc)) {
            Write-Utf8NoBomWithBackup -FilePath $npmrc -Content "registry=https://registry.npmmirror.com/`r`n"
        }

        $nVer = (& $nodeExe -v 2>$null)
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace([string]$nVer)) { throw "node.exe -v 验证失败" }
        Write-LabLog "Node.js LTS 部署成功 ($nVer)，已配置 npmmirror 并开启 corepack" "OK"
        [void](Add-LabItemResult -Category "开发环境" -Name "Node.js LTS v22 开发包" -Status "Success" -Reason "部署后已检测到目标文件/命令")
        return $true
    } catch {
        Write-LabLog "Node.js 部署失败: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "开发环境" -Name "Node.js LTS v22 开发包" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }
}

function Install-DevProfileCppW64Devkit {
    param(
        $Config,
        $MirrorContext,
        [string]$CacheDir
    )
    Write-LabLog "正在部署 [C/C++ 算法与实训绿色包] : w64devkit (GCC / G++ / GDB / Make 免装全套)" "STEP"

    $toolsDir = if ($Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $w64Dir = Join-Path $toolsDir "w64devkit"
    $w64Bin = Join-Path $w64Dir "bin"
    $gccExe = Join-Path $w64Bin "gcc.exe"
    $timeoutSec = if ($Config.settings.downloadTimeoutSec) { [int]$Config.settings.downloadTimeoutSec } else { 240 }
    $retryCount = if ($Config.settings.downloadRetryCount) { [int]$Config.settings.downloadRetryCount } else { 2 }

    # 钉死 v2.12.0 与 config componentSha256.dev_w64devkit 对应，不再追 latest。
    $rawUrl = "https://github.com/skeeto/w64devkit/releases/download/v2.12.0/w64devkit-x64-2.12.0.7z.exe"
    $isZip = ($rawUrl -match '\.zip$')
    $pkg = if ($isZip) { Join-Path $CacheDir "dev-w64devkit-x64.zip" } else { Join-Path $CacheDir "dev-w64devkit-x64.7z.exe" }
    $urls = Expand-GitHubMirrorUrls -RawGitHubUrl $rawUrl -MirrorContext $MirrorContext

    $w64Hash = Get-LabComponentSha256 -Config $Config -Id "dev_w64devkit"
    if (-not $w64Hash) {
        [void](Add-LabItemResult -Category "开发环境" -Name "C/C++ w64devkit 套件" -Status "Failed" -Reason "未配置 componentSha256.dev_w64devkit，拒绝下载执行（fail-closed）")
        return $false
    }
    $ok = Invoke-LabDownload -Urls $urls -OutFile $pkg -DisplayName "C/C++ w64devkit (GCC/G++/GDB)" -MinSizeBytes 30000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -ExpectedSha256 $w64Hash
    if (-not $ok) {
        [void](Add-LabItemResult -Category "开发环境" -Name "C/C++ w64devkit 套件" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }

    try {
        if (-not (Test-Path $toolsDir)) { New-Item -ItemType Directory -Path $toolsDir -Force | Out-Null }
        if (Test-Path $w64Dir) { Remove-Item $w64Dir -Recurse -Force -ErrorAction SilentlyContinue }

        if ($isZip) {
            Expand-LabArchive -ArchivePath $pkg -DestinationPath $toolsDir
        } elseif (Test-Path "C:\Program Files\7-Zip\7z.exe") {
            & "C:\Program Files\7-Zip\7z.exe" x $pkg "-o$toolsDir" -y | Out-Null
        } else {
            $p = Start-Process -FilePath $pkg -ArgumentList "-y -o`"$toolsDir`"" -Wait -PassThru
            if ($p.ExitCode -ne 0 -and -not (Test-Path $gccExe)) {
                throw "自解压返回异常代码 $($p.ExitCode)"
            }
        }

        if (-not (Test-Path $gccExe)) {
            $foundGcc = Get-ChildItem -Path $toolsDir -Recurse -Filter "gcc.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($foundGcc) { $w64Bin = $foundGcc.DirectoryName; $gccExe = $foundGcc.FullName }
        }
        if (-not (Test-Path $gccExe)) { throw "解压后未找到 gcc.exe" }

        Add-ToSystemPath $w64Bin
        Update-SessionPath
        $gVer = (& $gccExe --version 2>$null | Select-Object -First 1)
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace([string]$gVer)) { throw "gcc.exe --version 验证失败" }
        Write-LabLog "C/C++ w64devkit 部署成功 ($gVer)" "OK"
        Write-LabLog "   已自动加入 PATH: $w64Bin（开箱即享 gcc / g++ / gdb / make）" "INFO"
        [void](Add-LabItemResult -Category "开发环境" -Name "C/C++ w64devkit 套件" -Status "Success" -Reason "部署后已检测到目标文件/命令")
        return $true
    } catch {
        Write-LabLog "C/C++ w64devkit 部署失败: $($_.Exception.Message)" "ERROR"
        [void](Add-LabItemResult -Category "开发环境" -Name "C/C++ w64devkit 套件" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        return $false
    }
}

function Install-DevProfileJavaMaven {
    param(
        $Config,
        $MirrorContext,
        [string]$CacheDir
    )
    Write-LabLog "正在部署 [Java 后端实训包] : Adoptium OpenJDK 21 + Apache Maven 3.9.x + 阿里云仓库" "STEP"

    $toolsDir = if ($Config.settings.toolsInstallDir) { $Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $jdkDir = Join-Path $toolsDir "jdk21"
    $mvnDir = Join-Path $toolsDir "maven"
    $timeoutSec = if ($Config.settings.downloadTimeoutSec) { [int]$Config.settings.downloadTimeoutSec } else { 240 }
    $retryCount = if ($Config.settings.downloadRetryCount) { [int]$Config.settings.downloadRetryCount } else { 2 }

    $jdkOk = $false
    $mvnOk = $false

    # --- 1. OpenJDK 21 (清华 TUNA Adoptium 镜像动态解析) ---
    $jdkUrls = [System.Collections.Generic.List[string]]::new()
    try {
        $tunaIdx = Get-HttpText -Url "https://mirrors.tuna.tsinghua.edu.cn/Adoptium/21/jdk/x64/windows/" -TimeoutSec 10
        if ($tunaIdx) {
            $rxMatches = [regex]::Matches($tunaIdx, 'href="(OpenJDK21U-jdk_x64_windows_hotspot_[^"]+\.zip)"')
            if ($rxMatches.Count -gt 0) {
                $latestFile = ($rxMatches | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Descending | Select-Object -First 1)
                $jdkUrls.Add("https://mirrors.tuna.tsinghua.edu.cn/Adoptium/21/jdk/x64/windows/$latestFile")
            }
        }
    } catch {}
    $jdkUrls.Add("https://api.adoptium.net/v3/binary/latest/21/ga/windows/x64/jdk/hotspot/normal/eclipse")

    $jdkPkg = Join-Path $CacheDir "dev-openjdk21-x64.zip"
    $jdkChecksumUrls = [System.Collections.Generic.List[string]]::new()
    foreach ($ju in $jdkUrls) { if ($ju -like "*.zip") { $jdkChecksumUrls.Add($ju + ".sha256.txt") } }
    $jdkChecksumUrls.Add("https://api.adoptium.net/v3/checksum/latest/21/ga/windows/x64/jdk/hotspot/normal/eclipse")
    $jdkHash = Get-LabDevExpectedSha256 -Config $Config -Id "dev_openjdk21" -ChecksumUrls $jdkChecksumUrls.ToArray()
    if (-not $jdkHash) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Adoptium OpenJDK 21" -Status "Failed" -Reason "无法取得官方 SHA256 且未配置 componentSha256.dev_openjdk21，拒绝下载执行（fail-closed）")
    } elseif (Invoke-LabDownload -Urls $jdkUrls.ToArray() -OutFile $jdkPkg -DisplayName "Adoptium OpenJDK 21 (x64)" -MinSizeBytes 100000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -ExpectedSha256 $jdkHash) {
        try {
            $tmpJdk = Join-Path $CacheDir "_tmp_jdk21"
            if (Test-Path $tmpJdk) { Remove-Item $tmpJdk -Recurse -Force -ErrorAction SilentlyContinue }
            Expand-LabArchive -ArchivePath $jdkPkg -DestinationPath $tmpJdk

            $javaExeFound = Get-ChildItem -Path $tmpJdk -Recurse -Filter "java.exe" -ErrorAction SilentlyContinue |
                Where-Object { $_.Directory.Name -ieq "bin" } | Select-Object -First 1
            if (-not $javaExeFound) { throw "解压后未找到 bin\java.exe" }
            $jdkRootSrc = $javaExeFound.Directory.Parent.FullName

            if (Test-Path $jdkDir) { Remove-Item $jdkDir -Recurse -Force -ErrorAction SilentlyContinue }
            New-Item -ItemType Directory -Path $jdkDir -Force | Out-Null
            Copy-Item -Path (Join-Path $jdkRootSrc "*") -Destination $jdkDir -Recurse -Force
            Remove-Item $tmpJdk -Recurse -Force -ErrorAction SilentlyContinue

            Set-LabEnvVarSafe -Name "JAVA_HOME" -Value $jdkDir
            Add-ToSystemPath (Join-Path $jdkDir "bin")
            Update-SessionPath
            $javaExe = Join-Path $jdkDir "bin\java.exe"
            $javaVer = (& $javaExe -version 2>&1 | Select-Object -First 1)
            if (-not (Test-Path $javaExe) -or [string]::IsNullOrWhiteSpace([string]$javaVer)) { throw "java.exe -version 验证失败" }
            $jdkOk = $true
            Write-LabLog "OpenJDK 21 部署成功 ($javaVer)，JAVA_HOME = $jdkDir" "OK"
            [void](Add-LabItemResult -Category "开发环境" -Name "Adoptium OpenJDK 21" -Status "Success" -Reason "部署后已检测到目标文件/命令")
        } catch {
            Write-LabLog "OpenJDK 21 解压部署失败: $($_.Exception.Message)" "ERROR"
            [void](Add-LabItemResult -Category "开发环境" -Name "Adoptium OpenJDK 21" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        }
    } else {
        [void](Add-LabItemResult -Category "开发环境" -Name "Adoptium OpenJDK 21" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
    }

    # --- 2. Apache Maven 3.9.x (清华 TUNA 动态提取最新 3.9.x，避免旧版本号 404) ---
    $mvnUrls = [System.Collections.Generic.List[string]]::new()
    try {
        $mvnHtml = Get-HttpText -Url "https://mirrors.tuna.tsinghua.edu.cn/apache/maven/maven-3/" -TimeoutSec 10
        if ($mvnHtml) {
            $rxMatches = [regex]::Matches($mvnHtml, 'href="(3\.9\.\d+)/?"')
            if ($rxMatches.Count -gt 0) {
                $mVer = ($rxMatches | ForEach-Object { $_.Groups[1].Value } | Sort-Object { [version]$_ } -Descending | Select-Object -First 1)
                if ($mVer) {
                    $mvnUrls.Add("https://mirrors.tuna.tsinghua.edu.cn/apache/maven/maven-3/$mVer/binaries/apache-maven-$mVer-bin.zip")
                }
            }
        }
    } catch {}
    $mvnUrls.Add("https://archive.apache.org/dist/maven/maven-3/3.9.9/binaries/apache-maven-3.9.9-bin.zip")

    $mvnPkg = Join-Path $CacheDir "dev-maven3-bin.zip"
    $mvnSha256 = Get-LabComponentSha256 -Config $Config -Id "dev_maven"
    $mvnSha512 = ""
    if (-not $mvnSha256) {
        $mvnSha512 = Get-LabRemoteChecksum -Urls @($mvnUrls.ToArray() | ForEach-Object { $_ + ".sha512" }) -HexLength 128
    }
    if (-not $mvnSha256 -and -not $mvnSha512) {
        [void](Add-LabItemResult -Category "开发环境" -Name "Apache Maven 3.9" -Status "Failed" -Reason "无法取得 Apache 官方 SHA512 且未配置 componentSha256.dev_maven，拒绝下载执行（fail-closed）")
    } elseif ((Invoke-LabDownload -Urls $mvnUrls.ToArray() -OutFile $mvnPkg -DisplayName "Apache Maven 3.9.x" -MinSizeBytes 5000000 -TimeoutSec $timeoutSec -RetryCount $retryCount -ExpectedSha256 $mvnSha256) -and
        (-not $mvnSha512 -or (Get-FileHash -LiteralPath $mvnPkg -Algorithm SHA512 -ErrorAction SilentlyContinue).Hash -ieq $mvnSha512)) {
        try {
            $tmpMvn = Join-Path $CacheDir "_tmp_maven"
            if (Test-Path $tmpMvn) { Remove-Item $tmpMvn -Recurse -Force -ErrorAction SilentlyContinue }
            Expand-LabArchive -ArchivePath $mvnPkg -DestinationPath $tmpMvn

            $mvnCmdFound = Get-ChildItem -Path $tmpMvn -Recurse -Filter "mvn.cmd" -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $mvnCmdFound) { throw "解压后未找到 bin\mvn.cmd" }
            $mvnRootSrc = $mvnCmdFound.Directory.Parent.FullName

            if (Test-Path $mvnDir) { Remove-Item $mvnDir -Recurse -Force -ErrorAction SilentlyContinue }
            New-Item -ItemType Directory -Path $mvnDir -Force | Out-Null
            Copy-Item -Path (Join-Path $mvnRootSrc "*") -Destination $mvnDir -Recurse -Force
            Remove-Item $tmpMvn -Recurse -Force -ErrorAction SilentlyContinue

            Set-LabEnvVarSafe -Name "MAVEN_HOME" -Value $mvnDir
            Add-ToSystemPath (Join-Path $mvnDir "bin")
            Update-SessionPath

            # 同时注入阿里云镜像到 Maven 自带 conf\settings.xml 与用户 ~/.m2/settings.xml
            Write-LabMavenAliyunSettings -TargetPath (Join-Path $mvnDir "conf\settings.xml")
            Write-LabMavenAliyunSettings -TargetPath (Join-Path $env:USERPROFILE ".m2\settings.xml")

            $mvnCmd = Join-Path $mvnDir "bin\mvn.cmd"
            if (-not (Test-Path $mvnCmd)) { throw "mvn.cmd 验证失败" }
            $mvnOk = $true
            Write-LabLog "Apache Maven 部署成功并已注入阿里云仓库，MAVEN_HOME = $mvnDir" "OK"
            [void](Add-LabItemResult -Category "开发环境" -Name "Apache Maven 3.9 + 阿里云仓库" -Status "Success" -Reason "部署后已检测到目标文件/命令")
        } catch {
            Write-LabLog "Apache Maven 部署失败: $($_.Exception.Message)" "ERROR"
            [void](Add-LabItemResult -Category "开发环境" -Name "Apache Maven 3.9" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
        }
    } else {
        [void](Add-LabItemResult -Category "开发环境" -Name "Apache Maven 3.9" -Status "Failed" -Reason "下载、解压或部署失败，详见日志")
    }

    return ($jdkOk -and $mvnOk)
}

function Show-DevProfilesMenu {
    param(
        [Parameter(Mandatory = $true)]
        $Config,
        [Parameter(Mandatory = $true)]
        [string]$CacheDir,
        [bool]$IsAdmin = $false
    )

    $mirrorCtx = $null

    while ($true) {
        Update-SessionPath
        Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir

        $hasUv   = [bool](Get-Command "uv.exe" -ErrorAction SilentlyContinue)
        $hasNode = [bool](Get-Command "node.exe" -ErrorAction SilentlyContinue)
        $hasGcc  = [bool](Get-Command "gcc.exe" -ErrorAction SilentlyContinue)
        $hasJava = [bool](Get-Command "java.exe" -ErrorAction SilentlyContinue)
        $hasMvn  = [bool](Get-Command "mvn.cmd" -ErrorAction SilentlyContinue)

        $stUv   = if ($hasUv)   { "[[OK]已装]" } else { "[[SKIP]未装]" }
        $stNode = if ($hasNode) { "[[OK]已装]" } else { "[[SKIP]未装]" }
        $stGcc  = if ($hasGcc)  { "[[OK]已装]" } else { "[[SKIP]未装]" }
        $stJava = if ($hasJava -and $hasMvn) { "[[OK]已装]" } elseif ($hasJava) { "[[WARN]缺Maven]" } else { "[[SKIP]未装]" }

        Write-Host ""
        Write-Host "    分专业实训开发环境选装中心 & 全栈国内镜像大换源器（支持组合输入如 1,2 或 1-4）：" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "   [1] " -ForegroundColor Green -NoNewline
        Write-Host "$stUv Python 极速开发包   " -ForegroundColor White -NoNewline
        Write-Host " : uv / uvx 极速管理器 + 清华 PyPI 镜像 (5秒装 Python 建虚拟环境)" -ForegroundColor Gray

        Write-Host "   [2] " -ForegroundColor Cyan -NoNewline
        Write-Host "$stNode 前端全栈实训包      " -ForegroundColor White -NoNewline
        Write-Host " : Node.js LTS v22 绿色版 + corepack/pnpm + 阿里云 npmmirror" -ForegroundColor Gray

        Write-Host "   [3] " -ForegroundColor Cyan -NoNewline
        Write-Host "$stGcc C/C++ 算法实训包    " -ForegroundColor White -NoNewline
        Write-Host " : w64devkit 免装套件 (最新 GCC / G++ / GDB / Make 开箱即用)" -ForegroundColor Gray

        Write-Host "   [4] " -ForegroundColor Cyan -NoNewline
        Write-Host "$stJava Java 后端实训包     " -ForegroundColor White -NoNewline
        Write-Host " : 清华源 Adoptium OpenJDK 21 + Maven 3.9.x + 阿里云仓库满配" -ForegroundColor Gray

        Write-Host "   [5] " -ForegroundColor Magenta -NoNewline
        Write-Host " 全栈国内镜像一键大换源器" -ForegroundColor Yellow -NoNewline
        Write-Host " : 一次性配好 PyPI/uv、Conda、npm、Maven、Go、Rust 6大国内源" -ForegroundColor Gray

        Write-Host "   [0] " -ForegroundColor DarkGray -NoNewline
        Write-Host "返回主菜单" -ForegroundColor DarkGray
        Write-Host ""

        $sel = Read-Host "   请选择编号（支持多选如 1,2 或 1-5，0 返回）"
        if ([string]::IsNullOrWhiteSpace($sel) -or $sel.Trim() -eq "0") { return }

        $indices = Parse-SelectionIndices -InputText $sel -MaxIndex 5
        if ($indices.Count -eq 0) {
            Write-Host "   [!] 无效输入，请输入 1~5 或组合如 1,2" -ForegroundColor Red
            Start-Sleep -Milliseconds 900
            continue
        }

        $needNetworkInstall = ($indices | Where-Object { $_ -in @(1, 2, 3, 4) }).Count -gt 0
        if ($needNetworkInstall -and -not $mirrorCtx) {
            $mirrorCtx = Invoke-MirrorDetection -Config $Config
        }

        foreach ($i in $indices) {
            try {
                switch ($i) {
                    1 { [void](Install-DevProfilePythonUv -Config $Config -MirrorContext $mirrorCtx -CacheDir $CacheDir) }
                    2 { [void](Install-DevProfileNodeLts -Config $Config -MirrorContext $mirrorCtx -CacheDir $CacheDir) }
                    3 { [void](Install-DevProfileCppW64Devkit -Config $Config -MirrorContext $mirrorCtx -CacheDir $CacheDir) }
                    4 { [void](Install-DevProfileJavaMaven -Config $Config -MirrorContext $mirrorCtx -CacheDir $CacheDir) }
                    5 { [void](Invoke-DevMirrorsAllInOne) }
                }
            } catch {
                [void](Add-LabItemResult -Category "开发环境" -Name "开发环境选项 $i" -Status "Failed" -Reason "异常后继续后续选项：$($_.Exception.Message)")
            }
        }

        Write-Host ""
        Read-Host "   所选开发环境/换源操作已执行完成！按 Enter 返回选装中心"
    }
}
