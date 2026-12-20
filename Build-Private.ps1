$ErrorActionPreference = 'Stop'

function Write-SafeDiagnostic([string]$Stage) {
  $decision = 'unavailable'
  $reason = 'not_recorded'
  $sampleCount = 0
  $protocols = 'none'
  $reportPath = './bundle/out/cloud-update-report.json'

  if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
    try {
      $report = Get-Content -Raw -LiteralPath $reportPath | ConvertFrom-Json
      if ($report.decision -match '^[A-Za-z0-9_]{1,60}$') { $decision = [string]$report.decision }
      $samples = @($report.samples)
      $sampleCount = $samples.Count
      $protocolValues = @($samples | Where-Object { $null -ne $_.protocol } | ForEach-Object { [string]$_.protocol } | Select-Object -Unique)
      if ($protocolValues.Count -gt 0) { $protocols = $protocolValues -join ',' }

      $safeError = [string]$report.error
      $reason = switch -Regex ($safeError) {
        'Official SWF download returned HTTP' { 'source_http'; break }
        'invalid size|Invalid SWF|Truncated SWF' { 'source_or_swf_format'; break }
        'Generator failed with exit code' { 'generator_exit'; break }
        'Generator timed out' { 'generator_timeout'; break }
        'Generator returned success but created no candidate' { 'generator_output_missing'; break }
        'Candidate validator rejected' { 'candidate_validation'; break }
        'Protocol probe rejected' { 'protocol_probe'; break }
        'Independent samples do not agree' { 'protocol_consensus'; break }
        'different protocol' { 'protocol_determinism'; break }
        'nondeterministic build' { 'build_determinism'; break }
        'nondeterministic inner game' { 'inner_game_determinism'; break }
        'Protocol downgrade blocked' { 'protocol_downgrade'; break }
        default { 'pipeline_failure'; break }
      }
    } catch {
      $reason = 'report_unavailable'
    }
  }

  Write-Host ("SAFE_BUILD_DIAGNOSTIC stage={0} decision={1} reason={2} samples={3} protocols={4}" -f $Stage, $decision, $reason, $sampleCount, $protocols)
}

try {
  & ./bundle/scripts/Invoke-NorthTFMCloudUpdate.ps1 *> ./bundle/build-private.log
} catch {
  Write-SafeDiagnostic 'build'
  throw 'Private build or validation failed; nothing has been published.'
}

try {
  & python ./bundle/scripts/Test-ValidatorSafety.py ./bundle/out/validated-candidate.swf *> ./bundle/validation-private.log
  if ($LASTEXITCODE -ne 0) { throw 'Validation failed.' }
} catch {
  Write-SafeDiagnostic 'validator_safety'
  throw 'Private build or validation failed; nothing has been published.'
}

Write-Host 'Independent build, schema and corruption tests passed.'
