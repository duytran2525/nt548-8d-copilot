param(
    [ValidateSet('Frontend', 'Grafana', 'Argo')]
    [string]$Service = 'Frontend',
    [ValidateRange(1, 65535)]
    [int]$LocalPort
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$lab = Join-Path $root 'ops/.local/academy'
$instance = (Get-Content -LiteralPath (Join-Path $lab 'resources.json') -Raw | ConvertFrom-Json).instance_id.value
if ($instance -notmatch '^i-[a-z0-9]+$') { throw 'Expected the Academy instance from Terraform output.' }

$pluginBin = Join-Path $lab 'ssm/bin'
if (Test-Path -LiteralPath (Join-Path $pluginBin 'session-manager-plugin.exe')) {
    $env:Path = "$pluginBin;$env:Path"
}
if (!(Get-Command session-manager-plugin.exe -ErrorAction SilentlyContinue)) {
    throw 'Install the official AWS Session Manager plugin or place its bin directory under ops/.local/academy/ssm.'
}
$aws = Get-Command aws.exe -ErrorAction SilentlyContinue
$awsPath = if ($aws) { $aws.Source } else { Join-Path $env:LOCALAPPDATA 'Programs/Amazon/AWSCLIV2/aws.exe' }
if (!(Test-Path -LiteralPath $awsPath)) { throw 'AWS CLI not found.' }
$awsOptions = @('--profile', 'nt548', '--region', 'us-east-1', '--no-cli-pager')

$targets = @{
    Frontend = @{namespace = 'eightd-demo'; name = 'frontend'; port = 8080; local = 8089}
    Grafana = @{namespace = 'eightd-demo'; name = 'grafana'; port = 3000; local = 13000}
    Argo = @{namespace = 'argocd'; name = 'argocd-server'; port = 443; local = 8443}
}
$target = $targets[$Service]
if (!$LocalPort) { $LocalPort = $target.local }
$request = New-TemporaryFile
try {
    $probe = "/usr/local/bin/k3s kubectl -n $($target.namespace) get service $($target.name) -o jsonpath='{.spec.clusterIP}'"
    @{commands = @($probe); executionTimeout = @('20')} | ConvertTo-Json |
        Set-Content -LiteralPath $request.FullName -Encoding utf8NoBOM
    $commandId = & $awsPath ssm send-command @awsOptions --instance-ids $instance `
        --document-name AWS-RunShellScript --parameters "file://$($request.FullName)" `
        --query Command.CommandId --output text
    if ($LASTEXITCODE -ne 0 -or $commandId -notmatch '^[a-f0-9-]{36}$') { throw 'Could not query the Academy node.' }
} finally {
    Remove-Item -LiteralPath $request.FullName
}
& $awsPath ssm wait command-executed @awsOptions --instance-id $instance --command-id $commandId
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$address = (& $awsPath ssm get-command-invocation @awsOptions --instance-id $instance --command-id $commandId `
    --query StandardOutputContent --output text | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $address -notmatch '^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$') {
    throw 'The cluster service address could not be resolved through the Academy session.'
}
& $awsPath ssm start-session @awsOptions --target $instance `
    --document-name AWS-StartPortForwardingSessionToRemoteHost `
    --parameters "host=$address,portNumber=$($target.port),localPortNumber=$LocalPort"
exit $LASTEXITCODE
