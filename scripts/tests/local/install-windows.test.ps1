$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../../install-windows.ps1')

function Assert-Equal($Expected, $Actual) {
    if ($Expected -cne $Actual) { throw "Expected [$Expected], got [$Actual]" }
}

function Read-Host { return $script:answer }
$answer = ''
try { Confirm-Phase 'Test'; throw 'Expected refusal' }
catch { if ($_.Exception.Message -notlike 'Cancelled*') { throw } }
$answer = 'y'
Confirm-Phase 'Test'

function Start-Process { [pscustomobject]@{ ExitCode = $script:exitCode } }
$exitCode = 42
try { Invoke-WslAdmin @('--update'); throw 'Expected native failure' }
catch { if ($_.Exception.Message -notlike 'WSL operation failed (42)*') { throw } }
$exitCode = 3010
Invoke-WslAdmin @('--update')

function Get-SupportedArchitecture { return 'amd64' }
function Confirm-Phase($Action) { $script:actions.Add($Action) }
function Invoke-WslAdmin([string[]]$Arguments) { $script:actions.Add(($Arguments -join ' ')) }
function Find-DockerDesktop { if ($script:dockerPresent) { return 'Docker Desktop.exe' } }
function Install-DockerDesktop($Architecture) {
    $script:actions.Add("install-docker:$Architecture")
    $script:dockerPresent = $true
    return $true
}
function Get-Process { return $true }
function Invoke-RepositorySetup($Commit) { $script:actions.Add("checkout:$Commit") }
function Invoke-WslCapture([string[]]$Arguments) {
    $text = switch -Wildcard ($Arguments -join ' ') {
        '--version' { if ($script:wslVersion) { "WSL localized: $script:wslVersion" } }
        '--status' { '' }
        '--list --verbose' { if ($script:generation) { "* Ubuntu-24.04 LocalizedState $script:generation" } }
        '* /etc/os-release' { 'ID=ubuntu' + "`n" + 'VERSION_ID="24.04"' }
        '* id -u' { '1000' }
        '* bash -c unset DOCKER_HOST*' {
            $probe = $Arguments[-1]
            if ($probe -notlike 'unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG; test -S /var/run/docker.sock &&*' -or
                $probe -notlike '*docker --host unix:///var/run/docker.sock info*docker --host unix:///var/run/docker.sock compose version*') {
                throw 'Docker preflight did not use the guarded local probe.'
            }
        }
    }
    $code = if ($Arguments[0] -in @('--version', '--status') -and -not $script:wslVersion) { 1 } else { 0 }
    [pscustomobject]@{ Code = $code; Text = $text -join "`n" }
}

function wsl.exe {
    $script:actions.Add(($args -join ' '))
    if ($args[0] -eq '--install') { $script:generation = 2 }
    $global:LASTEXITCODE = 0
}

$revision = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
$actions = [Collections.Generic.List[string]]::new()
$wslVersion = ''
Start-LocalInstall $revision
Assert-Equal '--install --no-distribution' $actions[1]
Assert-Equal 2 $actions.Count

$actions.Clear()
$wslVersion = '2.0.0'
$generation = 2
Start-LocalInstall $revision
Assert-Equal '--update' $actions[1]

$actions.Clear()
$wslVersion = '2.4.10'
$generation = 1
try { Start-LocalInstall $revision; throw 'Expected WSL 1 stop' }
catch { if ($_.Exception.Message -notlike 'Ubuntu-24.04 uses WSL 1*') { throw } }
Assert-Equal 0 $actions.Count

$generation = 2
$dockerPresent = $false
Start-LocalInstall $revision
Assert-Equal "install-docker:amd64|checkout:$revision" ($actions -join '|')

$actions.Clear()
Start-LocalInstall $revision
Assert-Equal "checkout:$revision" ($actions -join '|')

$actions.Clear()
$generation = $null
Start-LocalInstall $revision
Assert-Equal '--install -d Ubuntu-24.04 --no-launch' $actions[1]
Assert-Equal '-d Ubuntu-24.04' $actions[2]
Assert-Equal "checkout:$revision" $actions[3]

Write-Host 'PASS: Windows consent, native failure, reboot, missing/old WSL, manual conversion, Docker install and existing environment'
