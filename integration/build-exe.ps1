$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$base = Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'
if (!(Test-Path $base)) { throw "AHK v2 base missing: $base" }
$compiler = Join-Path $env:ProgramFiles 'AutoHotkey\Compiler\Ahk2Exe.exe'
if (!(Test-Path $compiler)) {
  $release = Invoke-RestMethod 'https://api.github.com/repos/AutoHotkey/Ahk2Exe/releases/latest'
  $asset = $release.assets | Where-Object { $_.name -match '^Ahk2Exe.*\.zip$' } | Select-Object -First 1
  if (!$asset) { throw 'Ahk2Exe release ZIP not found' }
  $dir = Join-Path $env:RUNNER_TEMP 'ahk-compiler'
  $zip = Join-Path $env:RUNNER_TEMP 'ahk-compiler.zip'
  Invoke-WebRequest $asset.browser_download_url -OutFile $zip
  Expand-Archive $zip $dir -Force
  $compiler = (Get-ChildItem $dir -Recurse -Filter Ahk2Exe.exe | Select-Object -First 1).FullName
}
if (!$compiler -or !(Test-Path $compiler)) { throw 'Ahk2Exe not found' }
$source = Join-Path $root 'server\launcher.ahk'
$output = Join-Path $root 'server\DischargeOrganizer.exe'
if (Test-Path $output) { Remove-Item $output }
$p = Start-Process $compiler -ArgumentList "/in `"$source`" /out `"$output`" /base `"$base`" /silent" -Wait -PassThru
if ($p.ExitCode -ne 0 -or !(Test-Path $output)) { throw "Ahk2Exe failed: $($p.ExitCode)" }
Write-Host "Compiled $output ($((Get-Item $output).Length) bytes)"
