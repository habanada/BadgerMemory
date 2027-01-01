# SPDX-FileCopyrightText: 2026 Selahattin Erkoc
# SPDX-License-Identifier: MIT
# Installs BadgerMemory for the current user: the program, the search path entry and the VS Code extension.
#
#   powershell -ExecutionPolicy Bypass -File install.ps1               program, search path, VS Code extension
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Agents       also connects the coding agents (badger setup)
#   powershell -ExecutionPolicy Bypass -File install.ps1 -Uninstall    removes what the script installed
#
# No administrator rights are needed. -WhatIf only shows what would be done.
[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\BadgerMemory'),
  [string]$ExtensionsDir,
  [switch]$Agents,
  [switch]$NoPath,
  [switch]$NoVsCode,
  [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$id = 'selahattinerkoc.badgermemory'
$program = Join-Path $InstallDir 'badger.exe'
$files = 'badger.exe', 'dcu32int.exe', 'LICENSE', 'DCU32INT-LICENSE.txt'

function Find-Code {
  $command = Get-Command code.cmd -ErrorAction SilentlyContinue
  if ($command) { return $command.Source }
  foreach ($path in "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd", "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd") {
    if (Test-Path -LiteralPath $path) { return $path }
  }
}

function Set-UserPath([bool]$Add) {
  $entries = @([Environment]::GetEnvironmentVariable('Path', 'User') -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $InstallDir.TrimEnd('\') })
  if ($Add) { $entries += $InstallDir }
  [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'User')
}

function Invoke-Code([string[]]$Arguments) {
  $code = Find-Code
  if (-not $code) {
    Write-Warning 'VS Code was not found; the extension was not changed.'
    return
  }
  if ($ExtensionsDir) { $Arguments += '--extensions-dir', $ExtensionsDir }
  & $code @Arguments
  if ($LASTEXITCODE -ne 0) { throw "VS Code ended with exit code $LASTEXITCODE" }
}

if ($Uninstall) {
  if ($Agents -and (Test-Path -LiteralPath $program) -and $PSCmdlet.ShouldProcess('coding agents', 'badger setup --remove --apply')) {
    & $program setup --remove --apply
  }
  if (-not $NoVsCode -and $PSCmdlet.ShouldProcess($id, 'remove the VS Code extension')) { Invoke-Code '--uninstall-extension', $id }
  if (-not $NoPath -and $PSCmdlet.ShouldProcess('search path of the user', "remove $InstallDir")) { Set-UserPath $false }
  foreach ($name in $files) {
    $file = Join-Path $InstallDir $name
    if ((Test-Path -LiteralPath $file) -and $PSCmdlet.ShouldProcess($file, 'delete')) { Remove-Item -LiteralPath $file }
  }
  Write-Host 'Removed. The memories stay: .badger in the projects and %APPDATA%\BadgerMemory.'
  return
}

$vsix = Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'badgermemory-*.vsix' | Select-Object -First 1
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'badger.exe'))) { throw 'badger.exe is not next to this script; extract the whole archive first.' }

if ($PSCmdlet.ShouldProcess($InstallDir, 'copy the program')) {
  New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
  foreach ($name in $files) {
    $source = Join-Path $PSScriptRoot $name
    if (Test-Path -LiteralPath $source) {
      Copy-Item -LiteralPath $source -Destination $InstallDir -Force
      Unblock-File -LiteralPath (Join-Path $InstallDir $name)
    }
  }
}
if (-not $NoPath -and $PSCmdlet.ShouldProcess('search path of the user', "add $InstallDir")) { Set-UserPath $true }
if (-not $NoVsCode -and $vsix -and $PSCmdlet.ShouldProcess($vsix.Name, 'install the VS Code extension')) {
  Invoke-Code '--install-extension', $vsix.FullName, '--force'
}
if ($Agents -and $PSCmdlet.ShouldProcess('coding agents', 'badger setup --apply')) { & $program setup --apply }

if ($WhatIfPreference) {
  Write-Host 'Nothing was changed.'
  return
}
Write-Host "Done. Program: $program"
if (-not $Agents) { Write-Host 'Coding agents (Claude Code, Codex) are connected with: install.ps1 -Agents' }
