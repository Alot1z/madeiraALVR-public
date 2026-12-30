<#
.SYNOPSIS
  Fetch upstream Madeira, report divergence, optionally fast-forward.

.DESCRIPTION
  Read-only unless -Merge is passed. The fork's own files (TROLLSTORE.md,
  trollstore/, scripts/, docs/, artifacts/, manifests/) are additions; a
  fast-forward is only attempted when the fork has no local commits on top of
  upstream. Never pushes.

.EXAMPLE
  ./scripts/sync-upstream.ps1
  ./scripts/sync-upstream.ps1 -Merge
#>
param(
  [string]$Repo = (Split-Path -Parent $PSScriptRoot),
  [string]$Upstream = 'https://github.com/willfaust/Madeira.git',
  [string]$Branch = 'main',
  [switch]$Merge
)

$ErrorActionPreference = 'Stop'
$remotes = @(& git -C $Repo remote)
if ($remotes -notcontains 'upstream') {
  Write-Output "adding upstream remote $Upstream"
  & git -C $Repo remote add upstream $Upstream
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

& git -C $Repo fetch upstream --prune --tags
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$head = (& git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
$counts = (& git -C $Repo rev-list --left-right --count "upstream/$Branch...HEAD").Trim()
$parts = $counts -split '\s+'
$behind = [int]$parts[0]
$ahead = [int]$parts[1]
Write-Output "branch=$head behind=$behind ahead=$ahead (upstream/$Branch)"
Write-Output "upstream/$Branch = $((& git -C $Repo rev-parse "upstream/$Branch").Trim())"

if (-not $Merge) {
  Write-Output 'read-only: pass -Merge to fast-forward when possible'
  exit 0
}
if ($ahead -gt 0) {
  Write-Output "refusing to merge: $ahead local commit(s) on $head; rebase or merge by hand"
  exit 3
}
& git -C $Repo merge --ff-only "upstream/$Branch"
exit $LASTEXITCODE
