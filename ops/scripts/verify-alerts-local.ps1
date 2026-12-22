param(
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$AppSha,
    [Parameter(Mandatory)][string[]]$Images,
    [int]$FaultHoldSeconds = 45
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$local = Join-Path $root 'ops/.local'
$configPath = Join-Path $Fixture 'ops/k8s/kustomization.yaml'
$namespace = 'eightd-demo'

$ctx = (kubectl config current-context).Trim()
if ($LASTEXITCODE -ne 0 -or $ctx -ne 'k3d-eightd-nt548') {
    throw "Refusing alert exercise outside context k3d-eightd-nt548 (got '$ctx')."
}

function Get-ReceiverEvents {
    $raw = kubectl -n $namespace exec deployment/alert-receiver -- python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8080/events', timeout=5).read().decode())"
    if ($LASTEXITCODE -ne 0) { throw 'Could not read alert-receiver events.' }
    return ($raw | Out-String | ConvertFrom-Json).events
}

function Get-ReportsProbe {
    $raw = kubectl -n $namespace exec deployment/prometheus -- wget -qO- 'http://127.0.0.1:9090/api/v1/query?query=probe_success%7Bjob%3D%22eightd-http%22%2Ccheck%3D%22reports-api%22%7D'
    if ($LASTEXITCODE -ne 0) { return $null }
    $obj = ($raw | Out-String | ConvertFrom-Json)
    if ($obj.data.result.Count -eq 0) { return $null }
    return [int]$obj.data.result[0].value[1]
}

$baselineEvents = @(Get-ReceiverEvents).Count
$env:EIGHTD_RELEASE_ARTIFACT_DIR = $Bundle
$env:GITHUB_SHA = $AppSha
node ops/scripts/set-release.mjs $configPath @Images 'fault'
if ($LASTEXITCODE -ne 0) { throw 'Failed applying fault patch.' }
git -C $Fixture add ops/k8s
git -C $Fixture commit -m 'O2 controlled alert exercise: inject HTTP 503'
$badRev = (git -C $Fixture rev-parse HEAD).Trim()
kubectl -n argocd annotate application eightd argocd.argoproj.io/refresh=normal --overwrite | Out-Null

$firstFailProbeUtc = $null
$firingEvent = $null
$deadline = [DateTime]::UtcNow.AddSeconds(180)
while ([DateTime]::UtcNow -lt $deadline) {
    $probe = Get-ReportsProbe
    if ($probe -eq 0 -and -not $firstFailProbeUtc) {
        $firstFailProbeUtc = [DateTime]::UtcNow.ToString('o')
        Write-Host "First failed reports-api probe at $firstFailProbeUtc"
    }
    $events = @(Get-ReceiverEvents)
    $newEvents = if ($events.Count -gt $baselineEvents) { $events[$baselineEvents..($events.Count - 1)] } else { @() }
    $firingEvent = $newEvents | Where-Object { $_.alertname -eq 'NT548ReportsDown' -and $_.status -eq 'firing' } | Select-Object -First 1
    if ($firingEvent -and $firstFailProbeUtc) { break }
    Start-Sleep -Seconds 2
}
if (-not $firingEvent) { throw 'Did not observe NT548ReportsDown firing notification.' }
Write-Host "Observed firing notification at $($firingEvent.receivedAt)"

# Hold fault briefly so sustained outage is unmistakable (>= FaultHoldSeconds from first failed probe).
if ($firstFailProbeUtc) {
    $elapsedFail = ([DateTime]::UtcNow - [DateTime]::Parse($firstFailProbeUtc).ToUniversalTime()).TotalSeconds
    if ($elapsedFail -lt $FaultHoldSeconds) {
        Start-Sleep -Seconds ([math]::Ceiling($FaultHoldSeconds - $elapsedFail))
    }
}

git -C $Fixture revert --no-edit $badRev
$restoredRev = (git -C $Fixture rev-parse HEAD).Trim()
kubectl -n argocd annotate application eightd argocd.argoproj.io/refresh=normal --overwrite | Out-Null

$firstOkProbeUtc = $null
$resolvedEvent = $null
$deadline = [DateTime]::UtcNow.AddSeconds(180)
while ([DateTime]::UtcNow -lt $deadline) {
    $probe = Get-ReportsProbe
    if ($probe -eq 1 -and -not $firstOkProbeUtc) {
        $firstOkProbeUtc = [DateTime]::UtcNow.ToString('o')
        Write-Host "First recovered reports-api probe at $firstOkProbeUtc"
    }
    $events = @(Get-ReceiverEvents)
    $newEvents = if ($events.Count -gt $baselineEvents) { $events[$baselineEvents..($events.Count - 1)] } else { @() }
    $resolvedEvent = $newEvents | Where-Object { $_.alertname -eq 'NT548ReportsDown' -and $_.status -eq 'resolved' } | Select-Object -First 1
    if ($resolvedEvent -and $firstOkProbeUtc) { break }
    Start-Sleep -Seconds 2
}
if (-not $resolvedEvent) { throw 'Did not observe NT548ReportsDown resolved notification.' }

function ConvertTo-UtcDateTime($Value) {
    if ($Value -is [DateTimeOffset]) { return $Value.UtcDateTime }
    if ($Value -is [DateTime]) { return $Value.ToUniversalTime() }
    return [DateTimeOffset]::Parse(
        [string]$Value,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [System.Globalization.DateTimeStyles]::AssumeUniversal
    ).UtcDateTime
}

function Format-UtcIso($Value) {
    return (ConvertTo-UtcDateTime $Value).ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
}

$firingDt = ConvertTo-UtcDateTime $firingEvent.receivedAt
$resolvedDt = ConvertTo-UtcDateTime $resolvedEvent.receivedAt
$firingIso = Format-UtcIso $firingDt
$resolvedIso = Format-UtcIso $resolvedDt
$firingDelay = if ($firstFailProbeUtc) { [math]::Round(($firingDt - (ConvertTo-UtcDateTime $firstFailProbeUtc)).TotalSeconds, 1) } else { $null }
$resolvedDelay = if ($firstOkProbeUtc) { [math]::Round(($resolvedDt - (ConvertTo-UtcDateTime $firstOkProbeUtc)).TotalSeconds, 1) } else { $null }

$result = [ordered]@{
    faultRevision = $badRev
    restoredRevision = $restoredRev
    firstFailedProbeUtc = $firstFailProbeUtc
    firingReceivedUtc = $firingIso
    firingDelaySeconds = $firingDelay
    firingTargetSeconds = 30
    firstRecoveredProbeUtc = $firstOkProbeUtc
    resolvedReceivedUtc = $resolvedIso
    resolvedDelaySeconds = $resolvedDelay
    resolvedTargetSeconds = 60
    firingEvent = $firingEvent
    resolvedEvent = $resolvedEvent
} | ConvertTo-Json -Depth 6
$result | Set-Content -LiteralPath (Join-Path $local 'alert-evidence.json') -Encoding utf8NoBOM
$result
