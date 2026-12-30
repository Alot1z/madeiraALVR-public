<#
.SYNOPSIS
  Clone upstream Madeira (with submodules) into a clean reference workspace.

.DESCRIPTION
  The fork itself is checked out at this repository's root. This script creates
  a separate, untouched upstream copy (default repo-upstream/) for diffing and
  for re-running docs/BUILDING.md from a clean tree. It never writes inside the
  fork's tracked files.

  Note from upstream docs/BUILDING.md: a recipient's recursive clone can fail
  on the FEX/Wine/dxmt submodules because the commits referenced by
  .gitmodules may exist only on the development machine. A partial clone is
  reported, not hidden.

.EXAMPLE
  ./scripts/clone-upstream.ps1
  ./scripts/clone-upstream.ps1 -Target .\repo-upstream
#>
param(
  [string]$Target = (Join-Path (Split-Path -Parent $PSScriptRoot) 'repo-upstream'),
  [string]$Remote = 'https://github.com/willfaust/Madeira.git',
  [string]$Commit = ''
)

$ErrorActionPreference = 'Stop'
if (Test-Path $Target) {
  $existing = @(Get-ChildItem $Target -Force)
  if ($existing.Count -gt 0) { throw "target exists and is not empty: $Target" }
}

Write-Output "cloning $Remote -> $Target (recursive)"
& git clone --recursive $Remote $Target
$cloneExit = $LASTEXITCODE
if ($cloneExit -ne 0) {
  Write-Output "clone-upstream: submodule or network failure (exit $cloneExit); tree left in place for inspection"
  exit $cloneExit
}

if ($Commit) {
  & git -C $Target checkout $Commit
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & git -C $Target submodule update --init --recursive
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$head = (& git -C $Target rev-parse HEAD).Trim()
$dirty = @(& git -C $Target status --porcelain).Count
Write-Output "upstream HEAD $head (dirty=$dirty)"
exit 0
