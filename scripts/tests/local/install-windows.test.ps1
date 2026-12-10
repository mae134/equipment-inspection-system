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

$repositorySetup = ${function:Invoke-RepositorySetup}
function Get-SupportedArchitecture { return 'amd64' }
function Confirm-Phase($Action) {
    $script:actions.Add($Action)
    if ($script:decline) { throw 'Cancelled. Rerun this script when ready.' }
}
function Invoke-WslAdmin([string[]]$Arguments) { $script:actions.Add(($Arguments -join ' ')) }
function Find-DockerDesktop { if ($script:dockerPresent) { return 'Docker Desktop.exe' } }
function Install-DockerDesktop($Architecture) {
    $script:actions.Add("install-docker:$Architecture")
    $script:dockerPresent = $true
    return $true
}
function Get-Process { return $true }
function Invoke-RepositorySetup($Commit, $Distribution) { $script:actions.Add("checkout:${Distribution}:$Commit") }

function Invoke-WslCapture([string[]]$Arguments) {
    $code = 0
    $text = switch ($Arguments -join ' ') {
        '--version' {
            if ($script:wslVersion) { "WSL バージョン: $script:wslVersion" } else { $code = 1 }
        }
        '--status' { if (-not $script:wslVersion) { $code = 1 } }
        '--list --all --quiet' {
            if ($script:discoveryFailure -eq 'quiet') { $code = 9 }
            $script:distros | ForEach-Object { $_.Name }
        }
        '--list --all --verbose' {
            if ($script:discoveryFailure -eq 'ambiguous') { break }
            if ($script:distros.Count -eq 0) {
                $code = -1
                'Linux 用 Windows サブシステムにインストールされているディストリビューションはありません。'
                'Error code: Wsl/WSL_E_DEFAULT_DISTRO_NOT_FOUND'
            } else {
                '  名前                  状態              バージョン'
                ' '
                foreach ($distro in $script:distros) { "* $($distro.Name)    実行中    $($distro.Generation)" }
                if ($script:discoveryFailure -eq 'duplicate') { "* $($script:distros[0].Name)    停止中    2" }
            }
        }
        default {
            $distro = $script:distros | Where-Object Name -ceq $Arguments[1]
            if ($Arguments[0] -ne '-d' -or $Arguments[2] -ne '--exec' -or -not $distro) {
                throw "Unexpected WSL command: $Arguments"
            }
            switch ($Arguments[3]) {
                'cat' {
                    Assert-Equal '/etc/os-release' $Arguments[4]
                    if ($distro.Code) { $code = $distro.Code }
                    "ID=$($distro.OS)"
                    $distro.Release
                }
                'id' {
                    Assert-Equal '-u' $Arguments[4]
                    $script:actions.Add("uid:$($distro.Name)")
                    '1000'
                }
                'bash' {
                    $probe = $Arguments[-1]
                    if ($probe -notlike 'unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG; test -S /var/run/docker.sock &&*' -or
                        $probe -notlike '*docker --host unix:///var/run/docker.sock info*docker --host unix:///var/run/docker.sock compose version*') {
                        throw 'Docker preflight did not use the guarded local probe.'
                    }
                    $script:actions.Add("probe:$($distro.Name)")
                }
                default { throw "Unexpected WSL operation: $Arguments" }
            }
        }
    }
    [pscustomobject]@{ Code = $code; Text = $text -join "`n" }
}

function New-Distro([string]$Name, [int]$Generation = 2, [string]$Release = 'VERSION_ID="24.04"', [string]$OS = 'ubuntu') {
    [pscustomobject]@{ Name = $Name; Generation = $Generation; OS = $OS; Release = $Release; Code = 0 }
}

function wsl.exe {
    if ($args.Count -gt 3 -and $args[2] -eq '--exec') {
        $script:actions.Add("native-checkout:$($args[1])")
        Assert-Equal 'bash' $args[3]
        $payload = [regex]::Match($args[-1], '<<<([a-zA-Z0-9+/=]+)').Groups[1].Value
        $scriptText = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload))
        if ($scriptText -notlike "*revision=$script:revision*") { throw 'Expected approved revision in checkout command.' }
    } else {
        $script:actions.Add(($args -join ' '))
        if ($args[0] -eq '--install') { $script:distros += New-Distro 'Ubuntu-24.04' }
    }
    $global:LASTEXITCODE = 0
}

function Assert-Stop($Pattern) {
    try { Start-LocalInstall $script:revision; throw 'Expected setup to stop' }
    catch { if ($_.Exception.Message -notlike $Pattern) { throw } }
}

function Assert-Reuse([string]$Name) {
    Start-LocalInstall $script:revision
    Assert-Equal "uid:$Name|probe:$Name|checkout:${Name}:$script:revision" ($script:actions -join '|')
    $script:actions.Clear()
}

$revision = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
$actions = [Collections.Generic.List[string]]::new()
$distros = @()
$wslVersion = ''
$discoveryFailure = ''
$decline = $false
Start-LocalInstall $revision
Assert-Equal '--install --no-distribution' $actions[1]
Assert-Equal 2 $actions.Count

$actions.Clear()
$wslVersion = '2.0.0'
$distros = @(New-Distro 'Ubuntu-24.04')
Start-LocalInstall $revision
Assert-Equal '--update' $actions[1]

$actions.Clear()
$wslVersion = '2.4.10'
$distros = @(New-Distro 'Ubuntu-24.04' 1)
Assert-Stop 'Ubuntu-24.04 uses WSL 1*'
Assert-Equal 0 $actions.Count

$distros = @(New-Distro 'Ubuntu-24.04')
$dockerPresent = $false
Start-LocalInstall $revision
Assert-Equal "uid:Ubuntu-24.04|install-docker:amd64|probe:Ubuntu-24.04|checkout:Ubuntu-24.04:$revision" ($actions -join '|')
$actions.Clear()
Assert-Reuse 'Ubuntu-24.04'

$wslVersion = '3.0.5.0'
$distros = @(New-Distro 'Ubuntu')
Assert-Reuse 'Ubuntu'
$distros = @(New-Distro '開発 Ubuntu')
Assert-Reuse '開発 Ubuntu'
& $repositorySetup $revision '開発 Ubuntu'
Assert-Equal 'native-checkout:開発 Ubuntu' ($actions -join '|')
$actions.Clear()

$distros = @(New-Distro 'Ubuntu'; New-Distro 'Ubuntu  Team'; New-Distro 'docker-desktop' 2 '' 'invalid')
$answer = '2'
Assert-Reuse 'Ubuntu  Team'
$answer = ''
Assert-Stop 'No valid Ubuntu distribution*'
Assert-Equal 0 $actions.Count

$distros = @(New-Distro 'Ubuntu' 2 'VERSION_ID="22.04"'; New-Distro 'Debian' 2 '' 'debian')
$decline = $true
Assert-Stop 'Cancelled*'
Assert-Equal 'Install Ubuntu 24.04 LTS in WSL?' ($actions -join '|')
Assert-Equal 'Ubuntu|Debian' ($distros.Name -join '|')
$actions.Clear()
$decline = $false
Start-LocalInstall $revision
Assert-Equal '--install -d Ubuntu-24.04 --no-launch' $actions[1]
Assert-Equal '-d Ubuntu-24.04' $actions[2]
Assert-Equal "uid:Ubuntu-24.04|probe:Ubuntu-24.04|checkout:Ubuntu-24.04:$revision" ($actions[3..5] -join '|')
$actions.Clear()

$distros = @(New-Distro 'Ubuntu-24.04' 2 'VERSION_ID="22.04"')
Assert-Stop 'Ubuntu-24.04 is already registered*'
Assert-Equal 0 $actions.Count
$distros = @(New-Distro 'Ubuntu')
foreach ($mode in @('quiet', 'ambiguous', 'duplicate')) {
    $discoveryFailure = $mode
    Assert-Stop 'Could not determine the registered WSL distributions*'
    Assert-Equal 0 $actions.Count
}
$discoveryFailure = ''
$distros[0].Code = 1
Assert-Stop 'Could not determine the OS of Ubuntu*'
$distros = @(New-Distro 'Ubuntu' 2 '')
Assert-Stop 'Could not determine the Ubuntu version of Ubuntu*'
Assert-Equal 0 $actions.Count

$distros = @()
$discoveryFailure = 'ambiguous'
Assert-Stop 'Could not determine the registered WSL distributions*'
Assert-Equal 0 $actions.Count
$discoveryFailure = ''
Start-LocalInstall $revision
Assert-Equal '--install -d Ubuntu-24.04 --no-launch' $actions[1]

Write-Host 'PASS: Windows consent, native failure, reboot, existing Ubuntu, WSL discovery and selection, install fallback, Docker and checkout propagation'
