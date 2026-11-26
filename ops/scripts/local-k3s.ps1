param(
    [string]$K3d = 'k3d',
    [string]$ArgoManifest = 'https://raw.githubusercontent.com/argoproj/argo-cd/v3.1.9/manifests/install.yaml',
    [switch]$VerifyRollback
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$local = Join-Path $root 'ops/.local'
$cluster = 'eightd-nt548'
$gitService = 'eightd-nt548-git'
$fixture = Join-Path $local 'gitops'
$fixtureOps = Join-Path $fixture 'ops'
$kubePath = Join-Path $local 'kubeconfig.yaml'

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Program failed with exit $LASTEXITCODE."
    }
}

function Invoke-Smoke([string]$Revision, [string]$ReportId) {
    $parameters = @('ops/scripts/cloud-smoke.py', $Revision, '--local', '--timeout', '600')
    if ($ReportId) { $parameters += @('--report-id', $ReportId) }
    $output = & python @parameters
    $code = $LASTEXITCODE
    foreach ($line in $output) { Write-Host $line }
    return @{ code = $code; output = $output }
}

Push-Location $root
try {
    New-Item -ItemType Directory -Path $local -Force | Out-Null
    $images = foreach ($service in @('frontend', 'backend', 'model')) {
        $source = "eightd-${service}:demo"
        $digest = docker image inspect --format '{{.Id}}' $source
        if ($LASTEXITCODE -ne 0 -or $digest -notmatch '^sha256:([a-f0-9]{12})') {
            throw 'Build the Compose images before preparing K3s.'
        }
        $target = "eightd-${service}:local-$($Matches[1])"
        Invoke-Checked docker @('tag', $source, $target)
        $target
    }

    $clusters = & $K3d cluster list -o json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Could not list k3d clusters.' }
    if ($cluster -notin $clusters.name) {
        Invoke-Checked $K3d @('cluster', 'create', $cluster,
            '--image', 'rancher/k3s:v1.33.5-k3s1', '--wait', '--timeout', '6m',
            '--api-port', '127.0.0.1:6550',
            '--kubeconfig-update-default=false', '--kubeconfig-switch-context=false',
            '--k3s-arg', '--disable=traefik,servicelb@server:0')
    }

    $config = & $K3d kubeconfig get $cluster
    if ($LASTEXITCODE -ne 0) { throw 'Could not write the dedicated kubeconfig.' }
    $config -replace 'https://host\.docker\.internal:', 'https://127.0.0.1:' |
        Set-Content -LiteralPath $kubePath -Encoding utf8NoBOM
    $env:KUBECONFIG = $kubePath

    Invoke-Checked $K3d (@('image', 'import') + $images + @('-c', $cluster))
    Invoke-Checked node @('ops/scripts/setup-demo.mjs')
    Invoke-Checked node @('ops/scripts/kube-demo.mjs', 'credentials')
    kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the argocd namespace.' }
    Invoke-Checked kubectl @('apply', '--server-side', '--force-conflicts', '-n', 'argocd', '-f', $ArgoManifest)

    if (!(Test-Path -LiteralPath (Join-Path $fixture '.git'))) {
        New-Item -ItemType Directory -Path $fixtureOps -Force | Out-Null
        Invoke-Checked git @('-C', $fixture, 'init', '--initial-branch=gitops-demo')
        Invoke-Checked git @('-C', $fixture, 'config', 'user.name', 'NT548 local demo')
        Invoke-Checked git @('-C', $fixture, 'config', 'user.email', 'demo@eightd.local')
    }
    Copy-Item -LiteralPath 'ops/k8s' -Destination $fixtureOps -Recurse -Force
    $configPath = Join-Path $fixtureOps 'k8s/kustomization.yaml'
    Invoke-Checked node (@('ops/scripts/set-release.mjs', $configPath) + $images)
    Invoke-Checked git @('-C', $fixture, 'add', 'ops/k8s')
    git -C $fixture diff --cached --quiet
    if ($LASTEXITCODE -eq 1) {
        Invoke-Checked git @('-C', $fixture, 'commit', '-m', 'Set the local verified image references')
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
    $gitIp = docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $gitService
    if ($LASTEXITCODE -ne 0 -or $gitIp -notmatch '^[0-9.]+$') { throw 'Could not resolve the internal Git address.' }
    Invoke-Checked node @('ops/scripts/kube-demo.mjs', 'application', "git://${gitIp}/eightd/.git")
    Invoke-Checked kubectl @('-n', 'argocd', 'rollout', 'status', 'deploy/argocd-repo-server', '--timeout=300s')

    $goodRevision = git -C $fixture rev-parse HEAD
    $good = Invoke-Smoke $goodRevision ''
    if ($good.code -ne 0) { throw 'Initial GitOps release did not pass.' }
    if ($VerifyRollback) {
        $reportId = kubectl -n eightd-demo exec deployment/backend -c backend -- env `
            EIGHTD_SMOKE_URL=http://frontend:8080 node /app/ops/scripts/create-demo-report.mjs
        if ($LASTEXITCODE -ne 0 -or $reportId -notmatch '^[a-f0-9-]{36}$') {
            throw 'Could not create the report used to test persistence.'
        }
        Invoke-Checked kubectl @('-n', 'eightd-demo', 'delete', 'pod', 'postgres-0', '--wait=true')
        Invoke-Checked kubectl @('-n', 'eightd-demo', 'wait', '--for=create', 'pod/postgres-0', '--timeout=180s')
        Invoke-Checked kubectl @('-n', 'eightd-demo', 'wait', '--for=condition=Ready', 'pod/postgres-0', '--timeout=180s')
        $afterDbRestart = Invoke-Smoke $goodRevision $reportId
        if ($afterDbRestart.code -ne 0) { throw 'The report did not survive PostgreSQL Pod replacement.' }

        Invoke-Checked node (@('ops/scripts/set-release.mjs', $configPath) + $images + @('fault'))
        Invoke-Checked git @('-C', $fixture, 'add', 'ops/k8s/kustomization.yaml')
        Invoke-Checked git @('-C', $fixture, 'commit', '-m', 'Inject the controlled demo failure')
        $badRevision = git -C $fixture rev-parse HEAD
        $bad = Invoke-Smoke $badRevision $reportId
        $clock = [Diagnostics.Stopwatch]::StartNew()
        Invoke-Checked git @('-C', $fixture, 'revert', '--no-edit', $badRevision)
        $reverted = git -C $fixture rev-parse HEAD
        $recovery = Invoke-Smoke $reverted $reportId
        $clock.Stop()
        if ($bad.code -eq 0 -or ($bad.output -join ' ') -notmatch 'returned HTTP 503') {
            throw 'The broken revision did not fail the expected API check.'
        }
        if ($recovery.code -ne 0) { throw 'Rollback did not restore the report and model checks.' }
        $report = ($recovery.output | Select-Object -Last 1) | ConvertFrom-Json
        $result = @{
            initialRevision = $goodRevision
            failedRevision = $badRevision
            restoredRevision = $reverted
            reportId = $report.reportId
            modelVersion = $report.modelVersion
            recoverySeconds = [math]::Round($clock.Elapsed.TotalSeconds, 1)
        } | ConvertTo-Json
        $result | Set-Content -LiteralPath (Join-Path $local 'gitops-evidence.json') -Encoding utf8NoBOM
        $result
    }

    Write-Host "Kubeconfig for this demo: $kubePath"
} finally {
    Pop-Location
}
