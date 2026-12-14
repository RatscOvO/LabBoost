$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
function Find-Usb {
    $hardware = @(Get-CimInstance -ClassName Win32_DiskDrive)
    foreach ($disk in @(Get-Disk)) {
        if ([string]$disk.BusType -ne 'USB' -or $disk.IsSystem -ne $false -or $disk.IsBoot -ne $false -or $disk.IsOffline -or $disk.IsClustered) {continue}
        $drive = @($hardware | Where-Object { $_.Index -eq $disk.Number })
        if ($drive.Count -ne 1 -or !$drive[0].PNPDeviceID) {continue}
        $parts = @(Get-Partition -DiskNumber $disk.Number)
        if (@($parts | Where-Object { $_.IsBoot -or $_.IsSystem }).Count) {continue}
        $letters = @($parts | Where-Object { $_.DriveLetter -match '^[a-zA-Z]$' } | ForEach-Object { "$($_.DriveLetter):" } | Sort-Object)
        if (!$letters.Count -or $letters -contains $env:SystemDrive) {continue}
        $item = [pscustomobject]@{
            number = [int]$disk.Number
            device = [string]$drive[0].PNPDeviceID
            model = [string]$disk.FriendlyName
            bytes = [long]$disk.Size
            letters = $letters
            partitions = $parts.Count
            unique = [string]$disk.UniqueId
        }
        $identity = [Text.Encoding]::UTF8.GetBytes(($item | ConvertTo-Json -Compress -Depth 4))
        $item | Add-Member -NotePropertyName token -NotePropertyValue ([Convert]::ToBase64String($identity)) -PassThru
    }
}
if (!$env:LABBOOST_USB_ID) {
    ConvertTo-Json -InputObject @(Find-Usb) -Depth 4 -Compress
    exit
}
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class LbEject {
 [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
 public static extern uint CM_Locate_DevNodeW(out uint dev, string instance, uint flags);
 [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
 public static extern uint CM_Request_Device_EjectW(uint dev, out int veto, StringBuilder name, uint size, uint flags);
}
'@
function Read-Blockers($disk, $since) {
    # Only accept fresh veto events for the device we just tried to eject.
    $filter = @{LogName='System';ProviderName='Microsoft-Windows-Kernel-PnP';Id=225;StartTime=$since}
    $seen = @{}
    foreach ($event in @(Get-WinEvent -FilterHashtable $filter -MaxEvents 64 -ErrorAction SilentlyContinue)) {
        try {
            if (!$event -or $event.TimeCreated -lt $since) {continue}
            $fields = @{}
            foreach ($d in ([xml]$event.ToXml()).Event.EventData.Data) {
                $fields[$d.GetAttribute('Name')] = $d.InnerText
            }
            $number = [int]$fields.ProcessId
            if ($fields.DeviceInstance -ne $disk.device -or $number -le 4 -or $seen[$number]) {continue}
            $seen[$number] = $true
            $proc = Get-Process -Id $number -ErrorAction Stop
            if ($proc.SessionId -ne (Get-Process -Id $PID).SessionId -or $proc.SessionId -eq 0) {continue}
            $started = $proc.StartTime
            if ($started -gt $since -or !$proc.Path -or $proc.MainWindowHandle -eq [IntPtr]::Zero) {continue}
            $exe = [IO.Path]::GetFileName($proc.Path)
            if ($exe -ne [IO.Path]::GetFileName([string]$fields.ProcessName)) {continue}
            if ($exe -match '^(explorer|LabBoost|electron|taskmgr|mmc|regedit|dwm|winlogon|svchost|services|lsass|csrss|smss|wininit|conhost|sihost|SecurityHealthHost|vmware.*|VirtualBox.*|VBox.*|msiexec|setup|powershell|pwsh|cmd|WindowsTerminal)\.exe$') {continue}
            if ($proc.Path.StartsWith(($env:SystemRoot+'\'),[StringComparison]::OrdinalIgnoreCase) -and $exe -notin @('notepad.exe','mspaint.exe')) {continue}
            $record = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$number"
            $owner = Invoke-CimMethod -InputObject $record -MethodName GetOwnerSid
            if ($owner.ReturnValue -ne 0 -or $owner.Sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {continue}
            if (Get-CimInstance -ClassName Win32_Service -Filter "ProcessId=$number") {continue}
            [pscustomobject]@{number=$number;exe=$exe;started=[string]$started.ToUniversalTime().Ticks;image=$proc.Path}
        } catch {continue}
    }
}
function Get-UsbWindows($disk) {
    $shell = New-Object -ComObject Shell.Application
    foreach ($window in @($shell.Windows())) {
        try {
            if ($window.FullName -ine (Join-Path $env:SystemRoot 'explorer.exe')) {continue}
            $folder = [string]$window.Document.Folder.Self.Path
            if ($folder -notmatch '^[A-Za-z]:\\' -or $disk.letters -notcontains $folder.Substring(0,2)) {continue}
            [pscustomobject]@{hwnd=[string]$window.HWND;folder=$folder;window=$window}
        } catch {continue}
    }
}
function Close-UsbWindow($result,$selection) {
    if ($result.code -eq 0) {return $result}
    $target = @($result.folders | Where-Object {$_.hwnd -ceq $selection.hwnd -and $_.folder -ceq $selection.folder})
    if ($target.Count -ne 1) {$result.note='窗口或设备已变化，未关闭窗口。';return $result}
    $note = '未能关闭窗口，请手动关闭。'
    try {
        $disk = @(Find-Usb | Where-Object { $_.token -ceq $env:LABBOOST_USB_ID })
        if ($disk.Count -eq 1) {
            $current = @(Get-UsbWindows $disk[0] | Where-Object {$_.hwnd -ceq $selection.hwnd -and $_.folder -ceq $selection.folder})
            if ($current.Count -eq 1 -and $current[0].window.Document.Folder.Self.Path -ceq $selection.folder) {
                $current[0].window.Quit()
                $note = '已请求关闭所选文件夹窗口。'
                Start-Sleep -Milliseconds 800
            }
        }
    } catch {}
    $after = Request-Removal
    $after.note = $note
    return $after
}
function Request-Removal {
    $matchesUsb = @(Find-Usb | Where-Object { $_.token -ceq $env:LABBOOST_USB_ID })
    if ($matchesUsb.Count -ne 1) {throw '设备或分区已变化，请重新检测'}
    $disk = $matchesUsb[0]
    [uint32]$dev = 0
    if ([LbEject]::CM_Locate_DevNodeW([ref]$dev,$disk.device,0) -ne 0) {throw '设备已离线，请刷新'}
    [int]$veto = 0
    $who = New-Object System.Text.StringBuilder 512
    $since = Get-Date
    $code = [LbEject]::CM_Request_Device_EjectW($dev,[ref]$veto,$who,512,0)
    $folders = @()
    $apps = @()
    if ($code -ne 0 -and $veto -in @(3,5)) {
        try {$folders = @(Get-UsbWindows $disk | Select-Object hwnd,folder)} catch {}
        Start-Sleep -Milliseconds 600
        try {$apps = @(Read-Blockers $disk $since)} catch {$apps = @()}
    }
    return @{code=$code;veto=$veto;reason=$who.ToString();apps=$apps;folders=$folders}
}
function Resolve-Blocker($result,$selection) {
    if ($result.code -eq 0) {return $result}
    $candidate = @($result.apps | Where-Object {
        $_.number -eq $selection.number -and $_.started -ceq $selection.started -and $_.image -ceq $selection.image
    })
    if ($candidate.Count -ne 1) {$result.note='占用已变化，未结束任何程序。';return $result}
    $app = $candidate[0]
    $note = '进程已变化或权限不足，未能确认关闭。'
    try {
        $proc = Get-Process -Id $app.number -ErrorAction Stop
        # Keep the process handle alive across identity verification and the action.
        $null = $proc.Handle
        if (!$proc.HasExited -and [string]$proc.StartTime.ToUniversalTime().Ticks -ceq $app.started -and $proc.Path -ceq $app.image -and $proc.MainWindowHandle -ne [IntPtr]::Zero) {
            if ($selection.mode -ceq 'force') {
                $proc.Kill()
                $note = '已请求强制结束 '+$app.exe+'。'
            } elseif ($selection.mode -ceq 'close') {
                $null = $proc.CloseMainWindow()
                $note = '已请求正常关闭，请检查保存提示。'
            } else {return $result}
            if ($proc.WaitForExit(3500)) {$note=$app.exe+' 已退出。'}
        }
    } catch {}
    $after = Request-Removal
    $after.note=$note
    return $after
}
$result = Request-Removal
if ($env:LABBOOST_USB_SELECTION) {
    $choice = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:LABBOOST_USB_SELECTION)) | ConvertFrom-Json
    if ($choice.mode -ceq "folder") {$result = Close-UsbWindow $result $choice}
    else {$result = Resolve-Blocker $result $choice}
}
$result | ConvertTo-Json -Depth 5 -Compress
