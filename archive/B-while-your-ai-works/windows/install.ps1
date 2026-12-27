<#
  Gremlets for Windows: answer Claude Code on this PC from your iPhone.

    powershell -ExecutionPolicy Bypass -File install.ps1 -Code <pairing code>
    powershell -ExecutionPolicy Bypass -File install.ps1 -Remove

  Installs the helper (gremlets-pc.js) into %LOCALAPPDATA%\Gremlets, starts it at sign-in (Startup folder, no
  window), and adds four hooks to Claude Code's user settings (a backup is kept). The pairing code is the Mac's
  (Gremlets menu > Add iPhone Widget > Copy Code), so the same iPhone app answers both computers. Needs Node 18+.

  The push key and the CloudKit key go in %APPDATA%\Gremlets\Push and \CloudKit (see README).
#>
param([string]$Code, [switch]$Remove, [switch]$NoHooks)
$ErrorActionPreference = 'Stop'
# One folder for the program and its data, outside AppData (packaged apps see a private copy of AppData).
$app = Join-Path $env:USERPROFILE '.gremlets'
$data = $app
$startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Gremlets.vbs'
$node = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $node) { Write-Host 'Gremlets needs Node.js (https://nodejs.org). Install it, then run this again.' -ForegroundColor Red; exit 1 }

function Stop-Helper {
  Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" | Where-Object { $_.CommandLine -like '*gremlets-pc.js*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($Remove) {
  Stop-Helper
  if (Test-Path $startup) { Remove-Item $startup -Force }
  if (Test-Path (Join-Path $app 'hooks.js')) { & $node (Join-Path $app 'hooks.js') (Join-Path $app 'gremlets-gate.js') --remove }
  Write-Host 'Gremlets for Windows is off. (Your pairing and keys are still in' $data ')'
  exit 0
}

New-Item -ItemType Directory -Force $app, $data, (Join-Path $data 'Push'), (Join-Path $data 'CloudKit') | Out-Null
foreach ($f in 'gremlets-pc.js', 'gremlets-gate.js', 'hooks.js', 'install.ps1', 'README.md') {
  if ((Join-Path $PSScriptRoot $f) -eq (Join-Path $app $f)) { continue }   # running the installed copy
  Copy-Item (Join-Path $PSScriptRoot $f) (Join-Path $app $f) -Force }

if ($Code) {
  $parts = $Code.Trim() -split '-', 2
  if ($parts.Count -ne 2) { Write-Host "That isn't a Gremlets pairing code." -ForegroundColor Red; exit 1 }
  $json = @{ room = $parts[0].ToLower(); secret = $parts[1] } | ConvertTo-Json -Compress
  [IO.File]::WriteAllText((Join-Path $data 'pc.json'), $json)
}
if (-not (Test-Path (Join-Path $data 'pc.json'))) { Write-Host 'Not paired yet: run again with -Code <the code from the Mac>.' -ForegroundColor Yellow }

# Start at sign-in, without a console window.
$pc = Join-Path $app 'gremlets-pc.js'
$logFile = Join-Path $data 'gremlets-pc.log'
$vbs = "CreateObject(""WScript.Shell"").Run """"""$node"""" """"$pc"""" --log"", 0, False"
[IO.File]::WriteAllText($startup, $vbs)
Stop-Helper
Start-Process wscript.exe -ArgumentList "`"$startup`"" -WindowStyle Hidden
Start-Sleep -Seconds 2

if (-not $NoHooks) { & $node (Join-Path $app 'hooks.js') (Join-Path $app 'gremlets-gate.js') }

try {
  $s = Invoke-RestMethod -Method Post -Uri 'http://127.0.0.1:47921/status' -Headers @{ 'X-Gremlets' = '1' } -TimeoutSec 5
  Write-Host ''
  Write-Host 'Gremlets for Windows is running.'
  Write-Host ('  paired:        ' + $s.paired)
  Write-Host ('  CloudKit key:  ' + $s.cloud + $(if ($s.cloudError) { ' (' + $s.cloudError + ')' }))
  Write-Host ('  push key:      ' + $s.pushKey)
  Write-Host ('  iPhone known:  ' + $s.phone + $(if (-not $s.phone) { ' (open the Gremlets app on the iPhone once)' }))
} catch { Write-Host 'The helper did not start. See' $logFile -ForegroundColor Red }
