<#
.SYNOPSIS
  Build Madeira.app and package Madeira-TrollStore.ipa on macOS.

.DESCRIPTION
  Encodes the order in docs/BUILDING.md: native static libraries first, then the
  Xcode app target in Debug (the configuration upstream says runs games), then
  Payload/ zip. It checks every input that BUILDING.md marks "not in the
  repository" and stops with the exact missing list instead of pretending the
  build happened. There is no Linux/Windows build path for Madeira.

  This produces an IPA only when all inputs are present on a Mac. It never
  pushes and never edits the source tree.

.EXAMPLE
  ./scripts/build-ipa.ps1
  ./scripts/build-ipa.ps1 -CheckOnly
#>
param(
  [string]$Repo = (Split-Path -Parent $PSScriptRoot),
  [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$isMac = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
  [System.Runtime.InteropServices.OSPlatform]::OSX)

$missing = New-Object System.Collections.Generic.List[string]
if (-not $isMac) { $missing.Add('macOS host (this script is running on Windows/Linux)') }
if (-not (Get-Command xcodebuild -ErrorAction SilentlyContinue)) {
  $missing.Add('xcodebuild (Xcode with the iOS SDK)')
}
foreach ($rel in @(
  'app/Madeira.xcodeproj',
  'app/Madeira/x86_64-vcruntime',
  'toolchains/llvm-ios-build',
  'toolchains/llvm-host-build',
  'FEX/build-ios/FEXCore/Source/libFEXCore.a',
  'app/Madeira/libdxmt_combined.a',
  'app/Madeira/arm64ec-windows'
)) {
  if (-not (Test-Path (Join-Path $Repo $rel))) { $missing.Add("missing input: $rel") }
}

if ($missing.Count -gt 0) {
  Write-Output 'build-ipa: Madeira cannot be built here. Missing:'
  foreach ($item in $missing) { Write-Output "  - $item" }
  Write-Output ''
Write-Output 'docs/BUILDING.md is the source of truth: the app target needs macOS + Xcode,'
Write-Output 'an LLVM built for iOS, the Metal Shader Converter package and the Microsoft'
Write-Output 'VC++ runtime files. No Madeira IPA is built in this repository; upstream'
Write-Output 'publishes its own release (docs/MADEIRA-IPA-STATUS.md).'
Write-Output 'For the reachable TrollStore artifact, run scripts/package-trollstore.ps1.'
  exit 2
}
if ($CheckOnly) {
  Write-Output 'build-ipa: all documented inputs are present'
  exit 0
}

$label = (& git -C $Repo rev-parse --short=12 HEAD).Trim()
$out = Join-Path $Repo "artifacts/ipa/madeira/$label"
$derived = Join-Path $Repo 'build/xcode-derived'
New-Item -ItemType Directory -Path $out -Force | Out-Null

Write-Output "xcodebuild Madeira (Debug, generic/platform=iOS) -> $derived"
& xcodebuild -project (Join-Path $Repo 'app/Madeira.xcodeproj') -scheme Madeira `
  -configuration Debug -destination 'generic/platform=iOS' `
  -derivedDataPath $derived -allowProvisioningUpdates build
if ($LASTEXITCODE -ne 0) { Write-Output "xcodebuild failed: exit=$LASTEXITCODE"; exit $LASTEXITCODE }

$app = Get-ChildItem $derived -Recurse -Directory -Filter 'Madeira.app' |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $app) { Write-Output 'build-ipa: xcodebuild succeeded but no Madeira.app was produced'; exit 1 }

$stage = Join-Path $out 'stage'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $stage 'Payload') -Force | Out-Null
Copy-Item $app.FullName (Join-Path $stage 'Payload') -Recurse

$ipa = Join-Path $out 'Madeira-TrollStore.ipa'
if (Test-Path $ipa) { Remove-Item $ipa -Force }
Push-Location $stage
& zip -qry $ipa 'Payload'
$zipExit = $LASTEXITCODE
Pop-Location
Remove-Item $stage -Recurse -Force
if ($zipExit -ne 0) { exit $zipExit }

$info = Join-Path $app.FullName 'Info.plist'
$plist = & plutil -convert json -o - $info | ConvertFrom-Json
$bytes = (Get-Item $ipa).Length
$sha = (Get-FileHash $ipa -Algorithm SHA256).Hash.ToLower()
$manifest = [ordered]@{
  schema              = 1
  kind                = 'trollstore-ipa'
  repo                = 'madeira'
  label               = $label
  bundle_id           = $plist.CFBundleIdentifier
  executable          = $plist.CFBundleExecutable
  min_ios             = $plist.MinimumOSVersion
  configuration       = 'Debug'
  signing             = 'unsigned (TrollStore signs on install)'
  built_at            = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  files               = @([ordered]@{ name = 'Madeira-TrollStore.ipa'; bytes = $bytes; sha256 = $sha })
  device_tested       = $false
}
$manifest | ConvertTo-Json -Depth 5 | Out-File (Join-Path $out 'manifest.json') -Encoding utf8
Write-Output "wrote $ipa ($bytes bytes, sha256 $sha)"
exit 0
