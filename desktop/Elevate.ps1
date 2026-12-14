$ErrorActionPreference = 'Stop'
try {
    $engine = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $scriptPath = Join-Path $PSScriptRoot 'app\LabBoost.ps1'
    $arguments = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $scriptPath + '"'),'-WebUI')
    Start-Process -FilePath $engine -WorkingDirectory $PSScriptRoot -ArgumentList $arguments -Verb RunAs
} catch {
    Write-Host $_.Exception.Message
    exit 1
}
