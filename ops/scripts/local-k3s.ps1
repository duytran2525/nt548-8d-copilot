param(
    [string]$K3d = 'k3d',
    [string]$ArgoManifest = 'https://raw.githubusercontent.com/argoproj/argo-cd/v3.1.9/manifests/install.yaml',
    [switch]$VerifyRollback,
    [switch]$VerifyAlerts,
    [int]$RolloutCount = 3
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$local = Join-Path $root 'ops/.local'
$bundle = Join-Path $local 'release-bundle'
$cluster = 'eightd-nt548'
$expectedContext = "k3d-$cluster"
$gitService = 'eightd-nt548-git'
$fixture = Join-Path $local 'gitops'
$fixtureOps = Join-Path $fixture 'ops'
$kubePath = Join-Path $local 'kubeconfig.yaml'
$namespace = 'eightd-demo'
$appSha = (git -C $root rev-parse HEAD).Trim()
if ($appSha -notmatch '^[a-f0-9]{40}$') { throw 'Could not resolve app commit SHA.' }

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Program failed with exit $LASTEXITCODE."
    }
}

function Assert-DemoContext {
    $ctx = (kubectl config current-context).Trim()
    if ($LASTEXITCODE -ne 0 -or $ctx -ne $expectedContext) {
        throw "Refusing to modify cluster: expected context '$expectedContext', got '$ctx'."
    }
}

function Invoke-Smoke([string]$Revision, [string]$ReportId, [string]$ReportHash, [string]$ExpectedModel) {
    $parameters = @('ops/scripts/cloud-smoke.py', $Revision, '--local', '--timeout', '600')
    if ($ReportId) { $parameters += @('--report-id', $ReportId) }
    if ($ReportHash) { $parameters += @('--report-hash', $ReportHash) }
    if ($ExpectedModel) { $parameters += @('--expected-model-version', $ExpectedModel) }
    $output = & python @parameters
    $code = $LASTEXITCODE
    foreach ($line in $output) { Write-Host $line }
    return @{ code = $code; output = $output }
}

function Invoke-Gate([string]$Action, [string]$RunId, [int]$TimeoutSeconds = 180) {
    Assert-DemoContext
    if ($Action -eq 'status') {
        $sql = "SELECT json_build_object('closed', closed, 'ownerRun', owner_run, 'analyzingCount', (SELECT count(*) FROM cnma_proresolve_reports WHERE status = 'Analyzing'))::text FROM nt548_release_gate WHERE id = 1;"
        $out = kubectl -n $namespace exec -i postgres-0 -- psql -X -U eightd -d eightd_demo -At -v ON_ERROR_STOP=1 -c $sql
        if ($LASTEXITCODE -ne 0) { throw 'Gate status query failed.' }
        return ($out | Out-String).Trim() | ConvertFrom-Json
    }
    if ($RunId -notmatch '^[a-zA-Z0-9._-]{1,64}$') { throw 'Invalid run ID for gate.' }
    if ($Action -eq 'close') {
        $sql = @"
BEGIN;
SELECT set_config('nt548.run_id', '$RunId', true);
DO `$`$
DECLARE v_closed boolean; v_owner varchar(64); v_req varchar(64) := current_setting('nt548.run_id');
BEGIN
    SELECT closed, owner_run INTO STRICT v_closed, v_owner FROM nt548_release_gate WHERE id = 1 FOR UPDATE;
    IF v_closed AND v_owner IS DISTINCT FROM v_req THEN
        RAISE EXCEPTION 'Gate closed by another run: %', COALESCE(v_owner, '<none>');
    END IF;
    UPDATE nt548_release_gate SET closed = TRUE, owner_run = v_req, closed_at = CASE WHEN v_closed THEN closed_at ELSE NOW() END WHERE id = 1;
END `$`$;
COMMIT;
"@
        $sql | kubectl -n $namespace exec -i postgres-0 -- psql -X -U eightd -d eightd_demo -At -v ON_ERROR_STOP=1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed closing gate for $RunId." }
        return $null
    }
    if ($Action -eq 'wait') {
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        while ($true) {
            $state = Invoke-Gate 'status' ''
            if (-not $state.closed -or $state.ownerRun -ne $RunId) {
                throw "Gate is not owned by $RunId."
            }
            if ([int]$state.analyzingCount -eq 0) { return $state }
            if ([DateTime]::UtcNow -ge $deadline) {
                throw "Drain timed out with $($state.analyzingCount) analyzing report(s)."
            }
            Start-Sleep -Seconds 2
        }
    }
    if ($Action -eq 'open') {
        $sql = @"
BEGIN;
SELECT set_config('nt548.run_id', '$RunId', true);
DO `$`$
DECLARE v_closed boolean; v_owner varchar(64); v_req varchar(64) := current_setting('nt548.run_id');
BEGIN
    SELECT closed, owner_run INTO STRICT v_closed, v_owner FROM nt548_release_gate WHERE id = 1 FOR UPDATE;
    IF v_closed AND v_owner IS NOT NULL AND v_owner <> v_req THEN
        RAISE EXCEPTION 'Refusing to open gate owned by another run: %', v_owner;
    END IF;
    UPDATE nt548_release_gate SET closed = FALSE, owner_run = NULL, closed_at = NULL WHERE id = 1;
END `$`$;
COMMIT;
"@
        $sql | kubectl -n $namespace exec -i postgres-0 -- psql -X -U eightd -d eightd_demo -At -v ON_ERROR_STOP=1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Failed opening gate for $RunId." }
        return $null
    }
    throw "Unsupported gate action: $Action"
}

function Set-ReleaseWithBundle([string]$ConfigPath, [string[]]$ImageRefs, [switch]$Fault, [string]$RolloutNonce) {
    $prevDir = $env:EIGHTD_RELEASE_ARTIFACT_DIR
    $prevSha = $env:GITHUB_SHA
    try {
        $env:EIGHTD_RELEASE_ARTIFACT_DIR = $bundle
        $env:GITHUB_SHA = $appSha
        $argsList = @('ops/scripts/set-release.mjs', $ConfigPath) + $ImageRefs
        if ($Fault) { $argsList += 'fault' }
        Invoke-Checked node $argsList
        if ($RolloutNonce) {
            $cfg = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            $patches = @()
            if ($cfg.PSObject.Properties['patches'] -and $cfg.patches) {
                $patches = @($cfg.patches | Where-Object { $_.patch -notmatch 'nt548\.io/rollout-nonce' })
            }
            $patches += [ordered]@{
                target = [ordered]@{ kind = 'Deployment'; name = 'backend' }
                patch = (@{
                    apiVersion = 'apps/v1'
                    kind = 'Deployment'
                    metadata = @{ name = 'backend' }
                    spec = @{
                        template = @{
                            metadata = @{
                                annotations = @{ 'nt548.io/rollout-nonce' = $RolloutNonce }
                            }
                        }
                    }
                } | ConvertTo-Json -Depth 8 -Compress)
            }
            $cfg | Add-Member -NotePropertyName patches -NotePropertyValue $patches -Force
            $cfg | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $ConfigPath -Encoding utf8NoBOM
        }
    } finally {
        $env:EIGHTD_RELEASE_ARTIFACT_DIR = $prevDir
        $env:GITHUB_SHA = $prevSha
    }
}

Push-Location $root
try {
    New-Item -ItemType Directory -Path $local, $bundle -Force | Out-Null
    $imageIds = [ordered]@{}
    $images = foreach ($service in @('frontend', 'backend', 'model')) {
        $source = "eightd-${service}:demo"
        $id = (docker image inspect --format '{{.Id}}' $source).Trim()
        if ($LASTEXITCODE -ne 0 -or $id -notmatch '^sha256:([a-f0-9]{12})[a-f0-9]{52}$') {
            throw "Build the Compose images before preparing K3s ($source missing)."
        }
        $imageIds[$service] = $id
        $target = "eightd-${service}:local-$($Matches[1])"
        Invoke-Checked docker @('tag', $source, $target)
        $target
    }
    $imageIds | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $bundle 'image-ids.json') -Encoding utf8NoBOM
    # Extract model-metrics.json directly from the exact model image selected for deployment (M1/M2).
    $tmpCid = (docker create 'eightd-model:demo').Trim()
    if ($LASTEXITCODE -ne 0 -or -not $tmpCid) { throw 'Could not create temp model container.' }
    try {
        Invoke-Checked docker @('cp', "${tmpCid}:/app/artifacts/metrics.json", (Join-Path $bundle 'model-metrics.json'))
    } finally {
        docker rm $tmpCid | Out-Null
    }
    $metrics = Get-Content -LiteralPath (Join-Path $bundle 'model-metrics.json') -Raw | ConvertFrom-Json
    $modelVersion = $metrics.model_version
    if ($modelVersion -notmatch '^[a-f0-9]{16}$') { throw "Invalid model_version in image metrics: $modelVersion" }

    $clusters = & $K3d cluster list -o json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Could not list k3d clusters.' }
    if ($cluster -notin $clusters.name) {
        Invoke-Checked $K3d @('cluster', 'create', $cluster,
            '--image', 'rancher/k3s:v1.33.5-k3s1',
            '--k3s-arg', '--disable=traefik@server:0',
            '--k3s-arg', '--disable=servicelb@server:0',
            '--wait')
    }
    Invoke-Checked $K3d @('kubeconfig', 'write', $cluster, '--output', $kubePath)
    $env:KUBECONFIG = $kubePath
    Assert-DemoContext

    Invoke-Checked $K3d (@('image', 'import', '-c', $cluster) + $images)
    Invoke-Checked node @('ops/scripts/kube-demo.mjs', 'credentials')
    kubectl get namespace argocd | Out-Null
    if ($LASTEXITCODE -ne 0) { Invoke-Checked kubectl @('create', 'namespace', 'argocd') }
    Invoke-Checked kubectl @('apply', '--server-side', '--force-conflicts', '-n', 'argocd', '-f', $ArgoManifest)

    if (!(Test-Path -LiteralPath (Join-Path $fixture '.git'))) {
        New-Item -ItemType Directory -Path $fixtureOps -Force | Out-Null
        Invoke-Checked git @('-C', $fixture, 'init', '--initial-branch=gitops-demo')
        Invoke-Checked git @('-C', $fixture, 'config', 'user.name', 'NT548 local demo')
        Invoke-Checked git @('-C', $fixture, 'config', 'user.email', 'demo@eightd.local')
    }
    if (Test-Path -LiteralPath (Join-Path $fixtureOps 'k8s')) {
        Remove-Item -LiteralPath (Join-Path $fixtureOps 'k8s') -Recurse -Force
    }
    Copy-Item -LiteralPath 'ops/k8s' -Destination $fixtureOps -Recurse -Force
    $configPath = Join-Path $fixtureOps 'k8s/kustomization.yaml'
    Set-ReleaseWithBundle -ConfigPath $configPath -ImageRefs $images -RolloutNonce 'baseline'
    Invoke-Checked git @('-C', $fixture, 'add', 'ops/k8s')
    git -C $fixture diff --cached --quiet
    if ($LASTEXITCODE -eq 1) {
        Invoke-Checked git @('-C', $fixture, 'commit', '-m', "Deploy $appSha baseline with gate and alert rules")
    } elseif ($LASTEXITCODE -ne 0) {
        throw 'Could not compare the GitOps snapshot.'
    }

    $running = docker ps --filter "name=^/$gitService$" --format '{{.Names}}'
    if ($LASTEXITCODE -ne 0) { throw 'Could not inspect the local Git service.' }
    if ($running -ne $gitService) {
        $existing = docker ps -a --filter "name=^/$gitService$" --format '{{.Names}}'
        if ($existing -eq $gitService) {
            Invoke-Checked docker @('start', $gitService)
        } else {
            Invoke-Checked docker @('build', '--tag', 'eightd-nt548-git-helper',
                '--file', 'ops/docker/demo-git.Dockerfile', 'ops/docker')
            Invoke-Checked docker @('run', '-d', '--name', $gitService, '--network', "k3d-$cluster",
                '--mount', "type=bind,source=$fixture,target=/git/eightd,readonly",
                'eightd-nt548-git-helper', 'daemon', '--reuseaddr', '--base-path=/git', '--export-all', '/git')
        }
    }
    $gitIp = (docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $gitService).Trim()
    if ($LASTEXITCODE -ne 0 -or $gitIp -notmatch '^[0-9.]+$') { throw 'Could not resolve the internal Git address.' }
    Invoke-Checked node @('ops/scripts/kube-demo.mjs', 'application', "git://${gitIp}/eightd/.git")
    Invoke-Checked kubectl @('-n', 'argocd', 'rollout', 'status', 'deploy/argocd-repo-server', '--timeout=300s')

    $goodRevision = (git -C $fixture rev-parse HEAD).Trim()
    $good = Invoke-Smoke $goodRevision '' '' $modelVersion
    if ($good.code -ne 0) { throw 'Initial GitOps release did not pass.' }

    if ($VerifyRollback) {
        # Ensure clean report fixture created inside the real cluster and capture canonical hash.
        $reportId = (kubectl -n $namespace exec deployment/backend -c backend -- env `
            EIGHTD_SMOKE_URL=http://frontend:8080 node /app/ops/scripts/create-demo-report.mjs | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $reportId -notmatch '^[a-f0-9-]{36}$') {
            throw "Could not create the report used to test persistence: $reportId"
        }
        $captured = Invoke-Smoke $goodRevision $reportId '' $modelVersion
        if ($captured.code -ne 0) { throw 'Initial strict report capture failed.' }
        $capturedJson = ($captured.output | Select-Object -Last 1) | ConvertFrom-Json
        $reportHash = $capturedJson.reportSha256
        if ($reportHash -notmatch '^[a-f0-9]{64}$') { throw 'Captured report hash missing.' }

        # Persistence across PostgreSQL Pod replacement.
        Invoke-Checked kubectl @('-n', $namespace, 'delete', 'pod', 'postgres-0', '--wait=true')
        Invoke-Checked kubectl @('-n', $namespace, 'wait', '--for=create', 'pod/postgres-0', '--timeout=180s')
        Invoke-Checked kubectl @('-n', $namespace, 'wait', '--for=condition=Ready', 'pod/postgres-0', '--timeout=180s')
        $afterDbRestart = Invoke-Smoke $goodRevision $reportId $reportHash $modelVersion
        if ($afterDbRestart.code -ne 0) { throw 'Report did not survive PostgreSQL Pod replacement.' }

        # Controlled RollingUpdate rollouts (with drain gate close/wait/open) preserving ID, 8 disciplines and hash.
        $rolloutResults = @()
        for ($i = 1; $i -le $RolloutCount; $i++) {
            $runId = "local-rollout-$i-" + [DateTime]::UtcNow.ToString('HHmmss')
            $oldPod = (kubectl -n $namespace get pods -l app=backend -o jsonpath='{.items[0].metadata.name}').Trim()
            Invoke-Gate 'close' $runId
            try {
                Invoke-Gate 'wait' $runId 180 | Out-Null
                Set-ReleaseWithBundle -ConfigPath $configPath -ImageRefs $images -RolloutNonce "rollout-$i-$runId"
                Invoke-Checked git @('-C', $fixture, 'add', 'ops/k8s')
                Invoke-Checked git @('-C', $fixture, 'commit', '-m', "Controlled rollout $i ($runId)")
                $rev = (git -C $fixture rev-parse HEAD).Trim()
                $check = Invoke-Smoke $rev $reportId $reportHash $modelVersion
                if ($check.code -ne 0) { throw "Controlled rollout $i failed verification." }
                $newPod = (kubectl -n $namespace get pods -l app=backend --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}').Trim()
                if ($newPod -eq $oldPod) { throw "Controlled rollout $i did not replace backend Pod ($oldPod)." }
                $rolloutResults += [ordered]@{
                    iteration = $i
                    runId = $runId
                    revision = $rev
                    oldPod = $oldPod
                    newPod = $newPod
                    reportId = $reportId
                    reportSha256 = $reportHash
                    modelVersion = $modelVersion
                    result = 'passed'
                }
                $goodRevision = $rev
            } finally {
                Invoke-Gate 'open' $runId
            }
        }

        # Controlled HTTP 503 failure & automatic git revert verifying old model version + report hash.
        $faultRunId = 'local-fault-' + [DateTime]::UtcNow.ToString('HHmmss')
        Invoke-Gate 'close' $faultRunId
        try {
            Invoke-Gate 'wait' $faultRunId 180 | Out-Null
            Set-ReleaseWithBundle -ConfigPath $configPath -ImageRefs $images -Fault -RolloutNonce "fault-$faultRunId"
            Invoke-Checked git @('-C', $fixture, 'add', 'ops/k8s')
            Invoke-Checked git @('-C', $fixture, 'commit', '-m', 'Inject the controlled demo failure')
            $badRevision = (git -C $fixture rev-parse HEAD).Trim()
            $bad = Invoke-Smoke $badRevision $reportId $reportHash $modelVersion
            $revertStartedUtc = [DateTime]::UtcNow.ToString('o')
            $clock = [Diagnostics.Stopwatch]::StartNew()
            Invoke-Checked git @('-C', $fixture, 'revert', '--no-edit', $badRevision)
            $reverted = (git -C $fixture rev-parse HEAD).Trim()
            $recovery = Invoke-Smoke $reverted $reportId $reportHash $modelVersion
            $clock.Stop()
            $revertEndedUtc = [DateTime]::UtcNow.ToString('o')
            if ($bad.code -eq 0 -or ($bad.output -join ' ') -notmatch '/api/cnma/EIGHTD_SRV/Reports\([^)]*\).*returned HTTP 503') {
                throw 'The broken revision did not fail the expected Reports API HTTP 503 check.'
            }
            if ($recovery.code -ne 0) { throw 'Rollback did not restore the report, hash and model checks.' }
        } finally {
            Invoke-Gate 'open' $faultRunId
        }

        $report = ($recovery.output | Select-Object -Last 1) | ConvertFrom-Json
        $evidence = [ordered]@{
            appSha = $appSha
            initialRevision = $goodRevision
            failedRevision = $badRevision
            restoredRevision = $reverted
            reportId = $report.reportId
            reportSha256 = $report.reportSha256
            modelVersion = $report.modelVersion
            modelSha256 = $metrics.model_sha256
            rollouts = $rolloutResults
            revertStartedUtc = $revertStartedUtc
            revertEndedUtc = $revertEndedUtc
            recoverySeconds = [math]::Round($clock.Elapsed.TotalSeconds, 1)
            imageIds = $imageIds
        } | ConvertTo-Json -Depth 8
        $evidence | Set-Content -LiteralPath (Join-Path $local 'gitops-evidence.json') -Encoding utf8NoBOM
        $evidence
    }

    if ($VerifyAlerts) {
        & (Join-Path $PSScriptRoot 'verify-alerts-local.ps1') -Fixture $fixture -Bundle $bundle -AppSha $appSha -Images $images
    }

    Write-Host "Kubeconfig for this demo: $kubePath"
} finally {
    Pop-Location
}
