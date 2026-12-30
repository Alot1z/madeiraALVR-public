<#
.SYNOPSIS
  Build, fakesign and verify the legacy TrollStore IPA pipeline.

.DESCRIPTION
  Runs scripts/container/build-trollstore-ipa.sh inside
  madeira-trollstore-builder (the storytold iOS toolchain plus ldid). The
  script compiles PhotoCraft's Rust library for aarch64-apple-ios, links it at
  -platform_version ios <IosMin>, embeds get-task-allow with ldid, zips
  Payload/, proves the result with scripts/verify-trollstore-ipa.py and writes
  artifacts/ipa/<label>/{PhotoCraft-TrollStore.ipa,manifest.json,verify.json,build.log}.

  This does not build Madeira itself: Madeira's app target needs macOS/Xcode
  and inputs that are not in the repository (docs/BUILDING.md). Use
  scripts/build-ipa.ps1 on a Mac for that.

.EXAMPLE
  ./scripts/package-trollstore.ps1
  ./scripts/package-trollstore.ps1 -IosMin 15.5 -Force -BuildImage
#>
param(
  [string]$Storytold = '',
  [string]$Root = (Split-Path -Parent $PSScriptRoot),
  [string]$IosMin = '15.5',
  [switch]$Force,
  [switch]$BuildImage
)

$ErrorActionPreference = 'Stop'
$image = 'madeira-trollstore-builder:local'

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
  throw 'docker is not on PATH; the iOS toolchain and ldid live in the builder image'
}
if ([string]::IsNullOrWhiteSpace($Storytold)) {
  throw 'Pass -Storytold <path> to the separate Storytold checkout; no machine-specific path is assumed.'
}
if (-not (Test-Path (Join-Path $Storytold 'ios/scripts/rust-photocraft.sh'))) {
  throw "Storytold checkout not found at $Storytold (needs ios/ and repos/photocraft)"
}

$null = & docker image inspect $image 2>$null
if ($BuildImage -or $LASTEXITCODE -ne 0) {
  Write-Output "building $image from $Root/builder"
  & docker build -t $image (Join-Path $Root 'builder')
  if ($LASTEXITCODE -ne 0) { throw "docker build failed with exit $LASTEXITCODE" }
}

$storyDocker = (Resolve-Path $Storytold).Path -replace '\\', '/'
$rootDocker = (Resolve-Path $Root).Path -replace '\\', '/'

$dockerArgs = @('run', '--rm', '-e', "IOS_MIN=$IosMin")
if ($Force) { $dockerArgs += @('-e', 'FORCE=1') }
$dockerArgs += @(
  '-v', "${storyDocker}:/work",
  '-v', "${rootDocker}:/fork",
  $image,
  'bash', '/fork/scripts/container/build-trollstore-ipa.sh'
)

Write-Output "PhotoCraft TrollStore build: iOS $IosMin (force=$([bool]$Force))"
& docker @dockerArgs
$code = $LASTEXITCODE
Write-Output "package-trollstore: exit=$code"
exit $code
