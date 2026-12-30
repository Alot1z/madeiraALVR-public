<#
.SYNOPSIS
  Prove a TrollStore IPA from the file on disk.

.DESCRIPTION
  Runs scripts/verify-trollstore-ipa.py: bundle layout, Info.plist, thin arm64
  iOS Mach-O, minOS against the target device, ad-hoc CodeDirectory, every
  code-page hash, and the embedded get-task-allow entitlement.

  -MadeiraEligibility additionally runs trollstore/verify-ipa.sh, which encodes
  Madeira's own (iOS 26+, JIT helper) requirements. Its non-zero exit is
  reported but does not change this script's exit code: a PhotoCraft IPA is
  expected to fail that Madeira-specific test.

.EXAMPLE
  ./scripts/verify-ipa.ps1 artifacts/ipa/0.10.0-f3fb5781ef43-trollstore15.5/PhotoCraft-TrollStore.ipa
#>
param(
  [Parameter(Mandatory = $true)][string]$Ipa,
  [string]$TargetIos = '15.5',
  [switch]$MadeiraEligibility
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$verifier = Join-Path $PSScriptRoot 'verify-trollstore-ipa.py'
if (-not (Test-Path $Ipa)) { throw "missing IPA: $Ipa" }

$py = (Get-Command python -ErrorAction SilentlyContinue)
if (-not $py) { $py = (Get-Command python3 -ErrorAction SilentlyContinue) }
if (-not $py) { throw 'python (or python3) is required for the verifier' }

& $py.Source $verifier (Resolve-Path $Ipa).Path --target-ios $TargetIos --json
$code = $LASTEXITCODE

if ($MadeiraEligibility) {
  Write-Output ''
  Write-Output '--- trollstore/verify-ipa.sh (Madeira-specific: iOS 26+, JIT helper) ---'
  $bash = (Get-Command bash -ErrorAction SilentlyContinue)
  if ($bash) {
    & $bash.Source (Join-Path $root 'trollstore/verify-ipa.sh') (Resolve-Path $Ipa).Path
    Write-Output "madeira-eligibility: exit=$LASTEXITCODE (expected non-zero for a non-Madeira IPA)"
  } else {
    Write-Output 'madeira-eligibility: skipped (bash not on PATH)'
  }
}

exit $code
