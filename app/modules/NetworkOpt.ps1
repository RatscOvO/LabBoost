# ==============================================================================
# LabBoost NetworkOpt Module v4.3 - 真实UDP测速最快DNS + Windows TCP/IP深度网络优化
# ==============================================================================

function Get-PrimaryNetworkAdapter {
    try {
        # 优先根据默认路由找 Metric 最小的已连网物理网卡
        $defaultRoutes = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric, InterfaceMetric

        $virtualPatterns = "Hyper-V|VMware|VirtualBox|Loopback|TAP-Windows|Wintun|ZeroTier|Tailscale|Meta|Clash|Sing-box|Bluetooth|Radmin"

        foreach ($route in $defaultRoutes) {
            $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction SilentlyContinue
            if ($adapter -and $adapter.Status -eq "Up") {
                if ($adapter.InterfaceDescription -notmatch $virtualPatterns -and $adapter.Name -notmatch $virtualPatterns) {
                    return $adapter
                }
            }
        }

        # 如果都被过滤（如虚拟机环境），回退到第一个有默认路由的 Up 网卡
        foreach ($route in $defaultRoutes) {
            $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction SilentlyContinue
            if ($adapter -and $adapter.Status -eq "Up") {
                return $adapter
            }
        }
    } catch {}
    return $null
}

function Test-DnsUdpLatency {
    param(
        [string]$DnsIp,
        [string]$QueryDomain = "mirrors.aliyun.com",
        [int]$TimeoutMs = 1500
    )

    # 构造标准 DNS A 记录 UDP 查询报文，绕过机房禁 Ping(ICMP) 的干扰，真实测量解析延迟
    try {
        $txId = [byte[]]@( (Get-Random -Minimum 1 -Maximum 254), (Get-Random -Minimum 1 -Maximum 254) )
        $header = [byte[]]@(
            $txId[0], $txId[1],
            0x01, 0x00, # Standard query, Recursion Desired
            0x00, 0x01, # QDCOUNT = 1
            0x00, 0x00, # ANCOUNT = 0
            0x00, 0x00, # NSCOUNT = 0
            0x00, 0x00  # ARCOUNT = 0
        )

        $qnameList = [System.Collections.Generic.List[byte]]::new()
        foreach ($label in $QueryDomain.Split('.')) {
            $bytes = [System.Text.Encoding]::ASCII.GetBytes($label)
            $qnameList.Add([byte]$bytes.Length)
            foreach ($b in $bytes) { $qnameList.Add($b) }
        }
        $qnameList.Add(0x00)
        # QTYPE = A (0x0001), QCLASS = IN (0x0001)
        $qtail = [byte[]]@(0x00, 0x01, 0x00, 0x01)

        $packet = New-Object byte[] ($header.Length + $qnameList.Count + $qtail.Length)
        [Array]::Copy($header, 0, $packet, 0, $header.Length)
        [Array]::Copy($qnameList.ToArray(), 0, $packet, $header.Length, $qnameList.Count)
        [Array]::Copy($qtail, 0, $packet, $header.Length + $qnameList.Count, $qtail.Length)

        $udp = New-Object System.Net.Sockets.UdpClient
        $udp.Client.ReceiveTimeout = $TimeoutMs
        $udp.Client.SendTimeout = $TimeoutMs
        $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Parse($DnsIp), 53)

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        [void]$udp.Send($packet, $packet.Length, $endpoint)
        $remoteEp = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
        $resp = $udp.Receive([ref]$remoteEp)
        $sw.Stop()
        $udp.Close()

        if ($resp -and $resp.Length -gt 12 -and $resp[0] -eq $txId[0] -and $resp[1] -eq $txId[1]) {
            return [PSCustomObject]@{
                Success   = $true
                LatencyMs = [int]$sw.ElapsedMilliseconds
            }
        }
    } catch {
        try { if ($udp) { $udp.Close() } } catch {}
    }

    return [PSCustomObject]@{
        Success   = $false
        LatencyMs = 9999
    }
}

function Measure-DnsAverage {
    param(
        [string]$DnsIp,
        [int]$Rounds = 2
    )
    $times = @()
    $domains = @("mirrors.aliyun.com", "www.baidu.com", "www.qq.com")
    for ($i = 0; $i -lt $Rounds; $i++) {
        $r = Test-DnsUdpLatency -DnsIp $DnsIp -QueryDomain $domains[$i % $domains.Count] -TimeoutMs 1500
        if ($r.Success) {
            $times += $r.LatencyMs
        }
    }
    if ($times.Count -gt 0) {
        return [PSCustomObject]@{
            Reachable = $true
            LatencyMs = [int](($times | Measure-Object -Average).Average)
        }
    }
    return [PSCustomObject]@{
        Reachable = $false
        LatencyMs = 9999
    }
}

function Save-NetworkBackup {
    param(
        [string]$RootDir,
        $Adapter
    )
    $backupFile = Join-Path $RootDir "logs\network_backup.json"
    if (Test-Path -LiteralPath $backupFile) {
        # 同机且新鲜才保留最早原始备份；跨机器携带/过期备份归档后重建，
        # 避免把旧机器 DNS/网卡索引套到新机器。
        try {
            $existing = Get-Content -LiteralPath $backupFile -Raw -Encoding UTF8 | ConvertFrom-Json
            $ageDays = 999
            $parsedTime = [datetime]::MinValue
            if ([datetime]::TryParse([string]$existing.BackupTime, [ref]$parsedTime)) {
                $ageDays = ((Get-Date) - $parsedTime).TotalDays
            }
            if ($existing.ComputerName -ieq $env:COMPUTERNAME -and $ageDays -le 30) { return }
            $archive = $backupFile + ".stale." + (Get-Date -Format "yyyyMMddHHmmss")
            Move-Item -LiteralPath $backupFile -Destination $archive -Force -ErrorAction Stop
            Write-LabLog "旧网络备份来自 $($existing.ComputerName)（$($existing.BackupTime)），已归档为 $archive 并重建本机备份" "WARN"
        } catch {
            Write-LabLog "旧网络备份无法核对，已保留不覆盖：$($_.Exception.Message)" "WARN"
            return
        }
    }

    try {
        $dnsClient = Get-DnsClientServerAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($Adapter.InterfaceGuid)"
        $regObj = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        $isStaticDns = $false
        if ($regObj -and -not [string]::IsNullOrWhiteSpace($regObj.NameServer)) {
            $isStaticDns = $true
        }

        $backup = [ordered]@{
            ComputerName   = $env:COMPUTERNAME
            BackupTime     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            InterfaceName  = $Adapter.Name
            InterfaceIndex = $Adapter.ifIndex
            InterfaceGuid  = $Adapter.InterfaceGuid
            WasStaticDns   = $isStaticDns
            OriginalDns    = @($dnsClient.ServerAddresses)
        }
        $backup | ConvertTo-Json -Depth 4 | Out-File -FilePath $backupFile -Encoding UTF8
        Write-LabLog "已备份原始网络配置至 logs\network_backup.json（随时可一键还原）" "DEBUG"
    } catch {
        Write-LabLog "备份原始网络配置失败: $($_.Exception.Message)" "DEBUG"
    }
}

function Restore-LabNetworkConfig {
    param([string]$RootDir)
    Write-LabLog "正在恢复原始网络与 DNS 配置..." "STEP"
    $backupFile = Join-Path $RootDir "logs\network_backup.json"
    $adapter = Get-PrimaryNetworkAdapter
    if (-not (Test-Path -LiteralPath $backupFile -PathType Leaf)) {
        [void](Add-LabItemResult -Category "校园网修复" -Name "网络恢复" -Status "Failed" -Reason "未找到网络备份 $backupFile，未擅自重置 DNS")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "未找到网络备份，未擅自重置 DNS" }
    }
    try {
        $backup = Get-Content -LiteralPath $backupFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($backup.ComputerName -and $backup.ComputerName -ine $env:COMPUTERNAME) {
            throw "网络备份来自另一台机器（$($backup.ComputerName)），拒绝套用到本机"
        }
        $targetAdapter = $null
        if ($backup.InterfaceGuid) {
            $targetAdapter = Get-NetAdapter -ErrorAction SilentlyContinue |
                Where-Object { [string]$_.InterfaceGuid -ieq [string]$backup.InterfaceGuid } | Select-Object -First 1
        }
        if (-not $targetAdapter) {
            throw "备份中的网卡 GUID $($backup.InterfaceGuid) 在本机不存在，拒绝按索引猜测恢复"
        }
        $targetIdx = $targetAdapter.ifIndex
        if ($backup.WasStaticDns -and @($backup.OriginalDns).Count -gt 0) {
            foreach ($dns in @($backup.OriginalDns)) {
                $ip = $null
                if (-not [System.Net.IPAddress]::TryParse([string]$dns, [ref]$ip)) { throw "备份 DNS 不合法：$dns" }
            }
            Set-DnsClientServerAddress -InterfaceIndex $targetIdx -ServerAddresses @($backup.OriginalDns) -ErrorAction Stop
            Write-LabLog "已恢复原静态 DNS: $($backup.OriginalDns -join ', ')" "OK"
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $targetIdx -ResetServerAddresses -ErrorAction Stop
            Write-LabLog "已恢复为自动获取 DNS (DHCP)" "OK"
        }
    } catch {
        [void](Add-LabItemResult -Category "校园网修复" -Name "网络恢复" -Status "Failed" -Reason $_.Exception.Message)
        return [PSCustomObject]@{ Status = "Failed"; Reason = $_.Exception.Message }
    }
    try {
        Remove-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" -Name "NetworkThrottlingIndex" -ErrorAction SilentlyContinue
        if (Get-Command "Remove-GitHubHostsBoost" -ErrorAction SilentlyContinue) {
            Remove-GitHubHostsBoost
        }
        & ipconfig /flushdns | Out-Null
    } catch {
        [void](Add-LabItemResult -Category "校园网修复" -Name "网络恢复" -Status "Partial" -Reason "DNS 已恢复，附加项清理失败：$($_.Exception.Message)")
        return [PSCustomObject]@{ Status = "Partial"; Reason = "DNS 已恢复，附加项清理失败" }
    }
    [void](Add-LabItemResult -Category "校园网修复" -Name "网络恢复" -Status "Success" -Reason "已按本机备份恢复 DNS，并清理 LabBoost Hosts 区块")
    return [PSCustomObject]@{ Status = "Success"; Reason = "已按本机备份恢复 DNS，并清理 LabBoost Hosts 区块" }
}

function Invoke-NetworkOptimization {
    param(
        [Parameter(Mandatory = $true)]
        $Config,
        [Parameter(Mandatory = $true)]
        [string]$RootDir
    )

    Write-LabLog "阶段 2/5 : 最快 DNS 竞速优选 + Windows 网络协议栈深度优化" "STEP"

    if (-not (Test-IsAdministrator)) {
        [void](Add-LabItemResult -Category "校园网优化" -Name "DNS 与 TCP/IP 底层优化" -Status "Skipped" -Reason "需要管理员权限；校园网认证、代理和 Hosts 检测仍由系统修复中心继续执行")
        return [PSCustomObject]@{ Status = "Partial"; Reason = "非管理员，DNS/TCP 底层优化已跳过" }
    }

    $adapter = Get-PrimaryNetworkAdapter
    if (-not $adapter) {
        Write-LabLog "未检测到已连接的活动物理网卡，跳过 DNS 设置" "WARN"
    } else {
        Write-LabLog "锁定活动网卡: [$($adapter.Name)] ($($adapter.InterfaceDescription))" "INFO"
        Save-NetworkBackup -RootDir $RootDir -Adapter $adapter

        # 读取当前 DNS 并测速作为基准
        $currentDnsList = @((Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
        $campusDns = $null
        if ($currentDnsList.Count -gt 0) {
            $firstCur = $currentDnsList[0]
            $curProbe = Measure-DnsAverage -DnsIp $firstCur -Rounds 2
            $script:LabStats.DnsLatencyBefore = $curProbe.LatencyMs
            Write-LabLog "当前原 DNS: $($currentDnsList -join ', ') (解析耗时: $(if($curProbe.Reachable){"$($curProbe.LatencyMs) ms"}else{"超时"}))" "INFO"

            # 判断是否是校园网/局域网内网 DNS（保留作备用可避免教务系统/校内服务器打不开）
            $knownPublic = @($Config.dnsProviders | ForEach-Object { $_.primary; $_.secondary })
            foreach ($d in $currentDnsList) {
                if ($d -match "^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)" -or ($knownPublic -notcontains $d)) {
                    $campusDns = $d
                    break
                }
            }
        }

        # 并发测速所有候选公共 DNS (真实 UDP 53 解析测速)
        Write-LabLog "正在对 $($Config.dnsProviders.Count) 组公共 DNS 进行真实 UDP 53 解析竞速..." "INFO"
        $dnsResults = @()
        foreach ($provider in $Config.dnsProviders) {
            $res = Measure-DnsAverage -DnsIp $provider.primary -Rounds 2
            $dnsResults += [PSCustomObject]@{
                Name      = $provider.name
                Primary   = $provider.primary
                Secondary = $provider.secondary
                Region    = $provider.region
                Reachable = $res.Reachable
                LatencyMs = $res.LatencyMs
            }
        }

        $sortedDns = $dnsResults | Sort-Object LatencyMs

        Write-Host ""
        Write-Host ("    " + (Format-DisplayPadRight "DNS 服务商" 26) + (Format-DisplayPadRight "主节点IP" 18) + (Format-DisplayPadRight "解析延迟" 11) + "状态") -ForegroundColor DarkGray
        Write-Host "    ──────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
        foreach ($d in $sortedDns) {
            $color = if (-not $d.Reachable) { "Red" } elseif ($d.LatencyMs -le 30) { "Green" } elseif ($d.LatencyMs -le 80) { "Yellow" } else { "DarkYellow" }
            $latStr = if ($d.Reachable) { "{0,4} ms" -f $d.LatencyMs } else { "  超时 " }
            $stStr = if ($d.Reachable) { "极速" } else { "不可达" }
            if ($d.Reachable -and $d.LatencyMs -gt 40) { $stStr = "可用" }

            Write-Host ("    " + (Format-DisplayPadRight $d.Name 26)) -ForegroundColor White -NoNewline
            Write-Host (Format-DisplayPadRight $d.Primary 18) -ForegroundColor DarkCyan -NoNewline
            Write-Host (Format-DisplayPadRight $latStr 11) -ForegroundColor $color -NoNewline
            Write-Host $stStr -ForegroundColor $color
        }
        Write-Host ""

        $bestList = @($sortedDns | Where-Object { $_.Reachable })
        if ($bestList.Count -gt 0) {
            $best1 = $bestList[0]
            $dnsToApply = [System.Collections.Generic.List[string]]::new()
            $dnsToApply.Add($best1.Primary)

            # 优先组合最快主 DNS + 其次快不同厂商 DNS（或保留校园网内网 DNS 防内网失效）
            if ($Config.settings.keepCampusDnsAsFallback -and $campusDns -and ($campusDns -ne $best1.Primary)) {
                $dnsToApply.Add($campusDns)
                Write-LabLog "智能融合策略: 主 DNS 用最快的 [$($best1.Name) $($best1.Primary)]，备用保留原校内 DNS [$campusDns] 确保校内网畅通！" "OK"
            } elseif ($bestList.Count -ge 2) {
                $dnsToApply.Add($bestList[1].Primary)
            } else {
                $dnsToApply.Add($best1.Secondary)
            }

            try {
                Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dnsToApply.ToArray() -ErrorAction Stop
                & ipconfig /flushdns | Out-Null
                $appliedDns = @((Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses)
                if (($appliedDns -join ',') -ne ($dnsToApply.ToArray() -join ',')) {
                    throw "DNS 写入后复查不一致：实际 $($appliedDns -join ',')"
                }
                $script:LabStats.BestDnsName = $best1.Name
                $script:LabStats.BestDnsServers = $dnsToApply.ToArray()
                $script:LabStats.DnsLatencyAfter = $best1.LatencyMs
                [void](Add-LabItemResult -Category "校园网优化" -Name "DNS 测速与切换" -Status "Success" -Reason "已切换为 $($dnsToApply -join ', ')，测速 $($best1.LatencyMs) ms，写入后复查通过；原 DNS 已备份")
            } catch {
                [void](Add-LabItemResult -Category "校园网优化" -Name "DNS 测速与切换" -Status "Failed" -Reason "$($_.Exception.Message)；尝试恢复原 DNS")
                try {
                    if ($currentDnsList.Count -gt 0) { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $currentDnsList -ErrorAction Stop }
                    else { Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop }
                } catch { Write-LabLog "恢复原 DNS 失败：$($_.Exception.Message)" "ERROR" }
            }
        } else {
            [void](Add-LabItemResult -Category "校园网优化" -Name "DNS 测速与切换" -Status "Partial" -Reason "所有公共 DNS 探测超时，保持原校园网 DNS 不变")
            $script:LabStats.BestDnsName = "保持校园网原DNS"
        }
    }

    # ==========================================================================
    # 多项 Windows 网络协议栈与吞吐量深度优化
    # ==========================================================================
    Write-LabLog "正在执行 Windows TCP/IP 协议栈与吞吐量多项优化..." "INFO"

    # 1. TCP 自动调优与 RSS/ECN/时间戳
    try {
        & netsh int tcp set global autotuninglevel=normal 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        & netsh int tcp set global rss=enabled 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        & netsh int tcp set global rsc=enabled 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        & netsh int tcp set global timestamps=disabled 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        & netsh int tcp set heuristics disabled 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        Write-LabLog "TCP 窗口自动调优 (AutoTuning=normal) + RSS 多核网卡分流 已启用" "OK"
        $script:LabStats.OptimizationsDone.Add("TCP窗口自动调优与RSS分流")
        [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 自动调优/RSS" -Status "Success" -Reason "netsh 命令退出码均为 0")
    } catch { [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 自动调优/RSS" -Status "Failed" -Reason $_.Exception.Message) }

    # 2. 拥塞控制算法优化 (CUBIC / CTCP)
    try {
        $tcpSet = Get-NetTCPSetting -SettingName Internet -ErrorAction SilentlyContinue
        if ($tcpSet) {
            try {
                Set-NetTCPSetting -SettingName Internet -CongestionProvider CUBIC -ErrorAction Stop
                Write-LabLog "TCP 拥塞控制算法已优化为 CUBIC（高带宽高并发下载提速）" "OK"
            } catch {
                & netsh int tcp set supplemental template=internet congestionprovider=ctcp 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
                Write-LabLog "TCP 拥塞控制算法已切换为 CTCP" "OK"
            }
            $script:LabStats.OptimizationsDone.Add("TCP高速拥塞控制算法")
            [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 拥塞控制" -Status "Success" -Reason "已设置并通过命令返回验证")
        }
    } catch { [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 拥塞控制" -Status "Failed" -Reason $_.Exception.Message) }

    # 3. 解除 Windows 后台多媒体网络节流限制 (NetworkThrottlingIndex)
    try {
        $mmPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"
        if (-not (Test-Path $mmPath)) { New-Item -Path $mmPath -Force | Out-Null }
        Set-ItemProperty -Path $mmPath -Name "NetworkThrottlingIndex" -Value 0xffffffff -Type DWord -Force -ErrorAction Stop
        Set-ItemProperty -Path $mmPath -Name "SystemResponsiveness" -Value 0 -Type DWord -Force -ErrorAction Stop
        Write-LabLog "已解除 Windows 网络节流限制 (NetworkThrottlingIndex = Unlimited)" "OK"
        $script:LabStats.OptimizationsDone.Add("解除系统网络节流")
        [void](Add-LabItemResult -Category "校园网优化" -Name "网络节流设置" -Status "Success" -Reason "注册表写入成功")
    } catch { [void](Add-LabItemResult -Category "校园网优化" -Name "网络节流设置" -Status "Failed" -Reason $_.Exception.Message) }

    # 4. 降低交互延迟 (禁用 Nagle 算法延迟) + 优化本地开发端口回收
    try {
        if ($adapter) {
            $ifaceReg = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($adapter.InterfaceGuid)"
            if (Test-Path $ifaceReg) {
                Set-ItemProperty -Path $ifaceReg -Name "TcpAckFrequency" -Value 1 -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -Path $ifaceReg -Name "TCPNoDelay" -Value 1 -Type DWord -Force -ErrorAction Stop
            }
        }
        $tcpParam = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters"
        Set-ItemProperty -Path $tcpParam -Name "TcpTimedWaitDelay" -Value 30 -Type DWord -Force -ErrorAction Stop
        Set-ItemProperty -Path $tcpParam -Name "MaxUserPort" -Value 65534 -Type DWord -Force -ErrorAction Stop
        & netsh int ipv4 set dynamicport tcp start=10000 num=55535 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "netsh 退出码 $LASTEXITCODE" }
        Write-LabLog "已优化低延迟发包 (TCPNoDelay) 与本地开发动态端口池 (10000-65535)" "OK"
        $script:LabStats.OptimizationsDone.Add("低延迟发包与动态端口扩展")
        [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 延迟/动态端口" -Status "Success" -Reason "注册表与 netsh 均返回成功；未修改 MTU")
    } catch { [void](Add-LabItemResult -Category "校园网优化" -Name "TCP 延迟/动态端口" -Status "Failed" -Reason $_.Exception.Message) }

    # 5. 禁用 Windows 传递优化 P2P（禁止后台帮别人传更新占带宽）
    try {
        $doPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization"
        if (-not (Test-Path $doPath)) { New-Item -Path $doPath -Force | Out-Null }
        Set-ItemProperty -Path $doPath -Name "DODownloadMode" -Value 0 -Type DWord -Force -ErrorAction Stop
        Write-LabLog "已关闭 Windows 更新 P2P 上传 (Delivery Optimization)，防止偷跑机房带宽" "OK"
        $script:LabStats.OptimizationsDone.Add("禁用更新P2P偷跑带宽")
        [void](Add-LabItemResult -Category "校园网优化" -Name "传递优化 P2P" -Status "Success" -Reason "注册表写入成功")
    } catch { [void](Add-LabItemResult -Category "校园网优化" -Name "传递优化 P2P" -Status "Failed" -Reason $_.Exception.Message) }

    # 6. 关闭活动网卡节能以太网 (EEE) 避免降速断流
    try {
        if ($adapter) {
            $eeeProps = Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -match "Energy|节能|Green|EEE|Power Saving" }
            foreach ($prop in $eeeProps) {
                try {
                    Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $prop.DisplayName -DisplayValue "Disabled" -ErrorAction SilentlyContinue
                } catch {}
            }
        }
    } catch {
        [void](Add-LabItemResult -Category "校园网优化" -Name "网卡节能设置" -Status "Failed" -Reason $_.Exception.Message)
    }
    $failed = @($script:LabStats.ItemResults | Where-Object { $_.Category -eq "校园网优化" -and $_.Status -in @("Failed", "Partial") })
    return [PSCustomObject]@{ Status = if ($failed.Count -eq 0) { "Success" } else { "Partial" }; Reason = "网络优化完成，失败/部分成功 $($failed.Count) 项" }
}
