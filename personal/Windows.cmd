@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $w=New-Object -ComObject WScript.Shell; $dir=(Get-Location).Path; $target=(Get-ChildItem -LiteralPath (Join-Path $dir 'LabBoost') -File -Filter '*-LabBoost.bat' | Select-Object -First 1).FullName; if(!$target -or !(Test-Path -LiteralPath '.\Nene.ico')){throw 'Extract the entire package first.'}; $link=Join-Path ([Environment]::GetFolderPath('Desktop')) 'LabBoost - Nene.lnk'; if(Test-Path -LiteralPath $link){throw 'Shortcut already exists.'}; $s=$w.CreateShortcut($link);$s.TargetPath=$target;$s.WorkingDirectory=Split-Path $target;$s.IconLocation=(Join-Path $dir 'Nene.ico')+',0';$s.Save(); Write-Host $link"
pause
