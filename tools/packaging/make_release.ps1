# SPDX-FileCopyrightText: 2026 Selahattin Erkoc
# SPDX-License-Identifier: MIT
# Packs the release archive from a built bin\badger.exe and the VS Code package (npm run package in editors\vscode).
#
#   powershell -ExecutionPolicy Bypass -File tools\packaging\make_release.ps1 -OutDir <folder>
param([Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
$version = (Get-Content -Raw (Join-Path $root 'editors\vscode\package.json') | ConvertFrom-Json).version
$sources = @(
  "$root\bin\badger.exe", "$root\bin\dcu32int.exe", "$root\editors\vscode\badgermemory-win32-x64-$version.vsix",
  "$root\LICENSE", "$root\editors\vscode\DCU32INT-LICENSE.txt", "$root\README.md", "$root\INSTALL.md", "$PSScriptRoot\install.ps1")
foreach ($source in $sources) { if (-not (Test-Path -LiteralPath $source)) { throw "missing: $source" } }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$stage = Join-Path $OutDir "BadgerMemory-$version-win64"
if (Test-Path -LiteralPath $stage) { throw "already there: $stage" }
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item -LiteralPath $sources -Destination $stage
$sums = Get-ChildItem -LiteralPath $stage -File | ForEach-Object { '{0} *{1}' -f (Get-FileHash -LiteralPath $_.FullName).Hash.ToLower(), $_.Name }
Set-Content -LiteralPath (Join-Path $stage 'SHA256SUMS.txt') -Value $sums -Encoding ascii
$zip = "$stage.zip"
Compress-Archive -Path "$stage\*" -DestinationPath $zip -Force
Set-Content -LiteralPath (Join-Path $OutDir 'SHA256SUMS.txt') -Value ('{0} *{1}' -f (Get-FileHash $zip).Hash.ToLower(), (Split-Path $zip -Leaf)) -Encoding ascii
Write-Host $zip
