<#
.SYNOPSIS
  Show every recorded build and re-check its artifact against the recorded hash.

.DESCRIPTION
  Reads manifests/builds.ndjson, keeps the latest row per label, resolves the
  artifact path relative to this repository, recomputes SHA-256 and prints
  OK / MISSING / MISMATCH. Where the artifact directory also has a
  manifest.json, every file it lists that sits beside the IPA (the archive and
  build.log) is checked against the recorded size and SHA-256 too, so a
  manifest that went stale after its build cannot pass. Exit 1 when any row or
  sidecar file does not match its recording.
#>
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$history = Join-Path $Root 'manifests/builds.ndjson'
if (-not (Test-Path $history)) {
  Write-Output "no builds recorded ($history)"
  exit 0
}

$rows = Get-Content $history | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json }
$latest = [ordered]@{}
foreach ($row in $rows) { $latest[$row.label] = $row }

$bad = 0
'{0,-46} {1,-9} {2,-8} {3,12}  {4}' -f 'label', 'target', 'min iOS', 'bytes', 'artifact'
'-' * 110
foreach ($label in ($latest.Keys | Sort-Object)) {
  $row = $latest[$label]
  $path = Join-Path $Root ($row.ipa -replace '/', '\')
  $state = 'OK'
  if (-not (Test-Path $path)) {
    $state = 'MISSING'
    $bad++
  } else {
    $hash = (Get-FileHash $path -Algorithm SHA256).Hash.ToLower()
    if ($hash -ne $row.sha256) { $state = 'MISMATCH'; $bad++ }
  }
  if ($state -eq 'OK') {
    # Sidecar files recorded in the artifact manifest (archive, build.log, …).
    # Entries with a path separator live inside the IPA and are covered by the
    # verifier, not by this size/hash check.
    $dir = Split-Path $path
    $manifestPath = Join-Path $dir 'manifest.json'
    if (Test-Path $manifestPath) {
      $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
      foreach ($file in $manifest.files) {
        if ($file.name -match '/') { continue }
        $filePath = Join-Path $dir $file.name
        if (-not (Test-Path $filePath)) { $state = "MISSING:$($file.name)"; $bad++; continue }
        $fileHash = (Get-FileHash $filePath -Algorithm SHA256).Hash.ToLower()
        $size = (Get-Item $filePath).Length
        if ($fileHash -ne $file.sha256 -or $size -ne $file.bytes) {
          $state = "STALE:$($file.name)"; $bad++
        }
      }
    }
  }
  '{0,-46} {1,-9} {2,-8} {3,12}  {4}' -f $label, "iOS $($row.target_device_ios)", $row.min_ios, $row.bytes, $state
}

if ($bad -gt 0) { exit 1 }
exit 0
