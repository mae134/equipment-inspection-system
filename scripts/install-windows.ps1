param([string]$Revision)

function Confirm-Phase([string]$Action) {
    $answer = Read-Host "$Action [y/N]"
    if ($answer -cnotin @('y', 'Y')) { throw 'Cancelled. Rerun this script when ready.' }
}

function Invoke-WslCapture([string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    $previousEncoding = [Console]::OutputEncoding
    $previousWslUtf8 = $env:WSL_UTF8
    try {
        # Windows PowerShell 5.1 で日本語を含む登録名を保持する。
        $env:WSL_UTF8 = '1'
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        $output = & wsl.exe @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        [Console]::OutputEncoding = $previousEncoding
        $env:WSL_UTF8 = $previousWslUtf8
    }
    [pscustomobject]@{ Code = $code; Text = (($output -join "`n") -replace '[\x00\uFEFF]', '') }
}

function Invoke-WslAdmin([string[]]$Arguments) {
    $process = Start-Process -FilePath wsl.exe -ArgumentList $Arguments -Verb RunAs -Wait -PassThru
    if ($process.ExitCode -notin @(0, 1641, 3010)) {
        throw "WSL operation failed ($($process.ExitCode)). Check Windows Update and virtualization, then rerun."
    }
    Write-Host 'Restart Windows, then rerun this script with the same revision.'
}

function Find-DockerDesktop {
    $paths = @(
        "$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe"
        "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
    )
    $entries = Get-ItemProperty -Path @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    ) -ErrorAction SilentlyContinue | Where-Object DisplayName -eq 'Docker Desktop'
    foreach ($entry in $entries) {
        if ($entry.InstallLocation) { $paths += Join-Path $entry.InstallLocation 'Docker Desktop.exe' }
    }
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    if ($entries) { throw 'Docker Desktop is registered but its executable is unavailable. Review the existing installation.' }
}

function Install-DockerDesktop([string]$Architecture) {
    Confirm-Phase 'Download the official Docker Desktop installer and install for this user with the WSL 2 backend?'
    $installer = Join-Path ([IO.Path]::GetTempPath()) ("DockerDesktop-" + [guid]::NewGuid() + '.exe')
    try {
        $source = "https://desktop.docker.com/win/main/$Architecture/Docker%20Desktop%20Installer.exe"
        Invoke-WebRequest -UseBasicParsing -Uri $source -OutFile $installer
        $signature = Get-AuthenticodeSignature -FilePath $installer
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Docker Inc(?:\.|,|$)') {
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.GetNameInfo('SimpleName', $false) -notmatch '^Docker Inc\.?$') {
                throw 'The downloaded installer does not have a valid Docker Inc. signature.'
            }
        }
        $process = Start-Process -FilePath $installer -ArgumentList 'install', '--user', '--backend=wsl-2' -Wait -PassThru
        if ($process.ExitCode -in @(1641, 3010)) {
            Write-Host 'Restart Windows, then rerun this script with the same revision.'
            return $false
        }
        if ($process.ExitCode -ne 0) { throw "Docker Desktop installer failed ($($process.ExitCode)). Review the installer output." }
        return $true
    } finally {
        if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -ErrorAction SilentlyContinue }
    }
}

function Invoke-RepositorySetup([string]$Commit, [string]$Distribution) {
    $bootstrap = @'
set -euo pipefail
confirm() {
  local answer
  [[ -t 0 ]] && IFS= read -r -p "$1 [y/N] " answer && [[ $answer == y || $answer == Y ]] ||
    { printf 'Cancelled.\n' >&2; exit 1; }
}
if ! command -v git >/dev/null; then
  printf 'Git and CA certificates are needed to obtain the checkout. APT may add dependencies.\n'
  if ! plan=$(LC_ALL=C apt-get -s --no-remove --no-install-recommends install git ca-certificates); then
    confirm 'Refresh Ubuntu package metadata with sudo?'
    sudo apt-get update
    plan=$(LC_ALL=C apt-get -s --no-remove --no-install-recommends install git ca-certificates)
  fi
  printf '%s\n' "$plan"
  confirm 'Install Git, CA certificates and the listed dependencies with sudo?'
  sudo apt-get --no-remove --no-install-recommends install git ca-certificates
fi
repository=https://github.com/mae134/equipment-inspection-system.git
root="$HOME/equipment-inspection-system"
revision=COMMIT_PLACEHOLDER
for variable in "${!GIT_@}"; do unset "$variable"; done
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
if [[ ! -e $root && ! -L $root ]]; then
  printf 'Repository: %s\nRevision: %s\nDestination: %s\n' "$repository" "$revision" "$root"
  confirm 'Clone the reviewed revision?'
  staging=$(mktemp -d -- "$HOME/.equipment-inspection-setup.XXXXXXXX")
  trap 'rm -rf -- "$staging"' EXIT
  git -c core.hooksPath=/dev/null clone --no-checkout -- "$repository" "$staging"
  git -C "$staging" -c core.hooksPath=/dev/null checkout --detach "$revision"
  # 同時に作成された既存ディレクトリも上書きしない。
  if ! mv -T --no-clobber -- "$staging" "$root" || [[ -d $staging ]]; then
    printf 'Could not publish checkout. Any existing destination was preserved.\n' >&2
    exit 1
  fi
  trap - EXIT
fi
if [[ -L $root || ! -d $root/.git ]] ||
    [[ $(git -C "$root" remote get-url origin) != "$repository" ]] ||
    [[ $(git -C "$root" rev-parse HEAD) != "$revision" ]] ||
    [[ -n $(git -C "$root" status --porcelain --untracked-files=all) ]]; then
  printf 'Checkout identity, revision or working tree differs. Review it manually; it was not updated.\n' >&2
  exit 1
fi
for script in install-windows.ps1 install-local.sh setup-local.sh run-local.sh lib/local.sh; do
  git -C "$root" show "${revision}:scripts/$script" | cmp -s - "$root/scripts/$script" ||
    { printf 'Reviewed script differs: %s\n' "$script" >&2; exit 1; }
done
exec "$root/scripts/install-local.sh"
'@
    # PowerShell 5.1 の引数引用処理でも Bash 本文と対話入力を分離する。
    $sourceText = $bootstrap.Replace('COMMIT_PLACEHOLDER', $Commit) -replace "`r", ''
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($sourceText))
    & wsl.exe -d $Distribution --exec bash -c "source <(base64 -d <<<$payload)"
    if ($LASTEXITCODE -ne 0) { throw "Ubuntu setup stopped ($LASTEXITCODE). Check its output and rerun after resolving the issue." }
}

function Get-SupportedArchitecture {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Open ordinary PowerShell. Only WSL component installation or update may request elevation.'
    }
    $os = Get-CimInstance Win32_OperatingSystem
    if ($os.ProductType -ne 1 -or [int]$os.BuildNumber -lt 22631 -or -not [Environment]::Is64BitOperatingSystem) {
        throw 'Use a serviced 64-bit Windows 11 release, build 22631 or later, supported by Docker Desktop.'
    }
    $machine = Get-CimInstance Win32_ComputerSystem
    if ($machine.TotalPhysicalMemory -lt 8GB -and (Get-CimInstance Win32_PhysicalMemory | Measure-Object Capacity -Sum).Sum -lt 8GB) {
        throw 'Docker Desktop requires 8 GB of system RAM.'
    }
    $cpu = @(Get-CimInstance Win32_Processor)[0]
    if (-not $machine.HypervisorPresent -and (-not $cpu.VirtualizationFirmwareEnabled -or -not $cpu.SecondLevelAddressTranslationExtensions)) {
        throw 'Enable hardware virtualization in UEFI and check CPU SLAT support, then rerun.'
    }
    switch ($cpu.Architecture) { 9 { 'amd64' }; 12 { 'arm64' }; default { throw 'Unsupported Windows processor architecture.' } }
}

function Get-WslRegistrations {
    $names = Invoke-WslCapture @('--list', '--all', '--quiet')
    $listing = Invoke-WslCapture @('--list', '--all', '--verbose')
    $failure = 'Could not determine the registered WSL distributions. Check wsl --list --verbose, then rerun.'
    if ($names.Code -ne 0 -or $names.Text.Contains([char]0xFFFD)) { throw $failure }
    if ([string]::IsNullOrWhiteSpace($names.Text)) {
        # quiet は空の一覧を返し、verbose はディストリビューション未登録を報告する。
        if ($listing.Code -ne 0 -and $listing.Text -match 'WSL_E_DEFAULT_DISTRO_NOT_FOUND\s*$') { return }
        throw $failure
    }
    if ($listing.Code -ne 0) { throw $failure }
    $rows = @($listing.Text -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -Skip 1)
    $registered = @($names.Text -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($rows.Count -ne $registered.Count -or @($registered | Sort-Object -Unique).Count -ne $registered.Count) {
        throw $failure
    }
    foreach ($name in $registered) {
        # 状態列の言語に依存せず、登録名と末尾の世代を照合する。
        $pattern = '^\s*\*?\s*' + [regex]::Escape($name) + '\s{2,}\S+(?: \S+)*\s{2,}([12])\s*$'
        $matchesForName = @($rows | Where-Object { $_ -match $pattern })
        if ($matchesForName.Count -ne 1 -or $matchesForName[0] -notmatch $pattern) { throw $failure }
        [pscustomobject]@{ Name = $name; Generation = [int]$Matches[1] }
        $row = $matchesForName[0]
        $rows = @($rows | Where-Object { $_ -cne $row })
    }
}

function Test-Ubuntu2404([string]$Distribution) {
    $info = Invoke-WslCapture @('-d', $Distribution, '--exec', 'cat', '/etc/os-release')
    $ids = [regex]::Matches($info.Text, '(?m)^ID=([^\r\n]*)')
    if ($info.Code -ne 0 -or $ids.Count -ne 1 -or $ids[0].Groups[1].Value -notmatch '^(?:[a-z0-9._-]+|"[a-z0-9._-]+")$') {
        throw "Could not determine the OS of $Distribution. Finish any pending WSL setup and rerun."
    }
    if ($ids[0].Groups[1].Value.Trim('"') -cne 'ubuntu') { return $false }
    $versions = [regex]::Matches($info.Text, '(?m)^VERSION_ID=([^\r\n]*)')
    if ($versions.Count -ne 1 -or $versions[0].Groups[1].Value -notmatch '^(?:[0-9]+(?:\.[0-9]+)*|"[0-9]+(?:\.[0-9]+)*")$') {
        throw "Could not determine the Ubuntu version of $Distribution. Check /etc/os-release and rerun."
    }
    return $versions[0].Groups[1].Value.Trim('"') -ceq '24.04'
}

function Start-LocalInstall([string]$Commit) {
    if ($Commit -cnotmatch '^[0-9a-f]{40}$') { throw 'Provide -Revision with the full lowercase commit SHA used to download this script.' }
    $architecture = Get-SupportedArchitecture
    $version = Invoke-WslCapture @('--version')
    if ($version.Code -ne 0 -or $version.Text -notmatch '(?m)^[^\r\n]*?([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)') {
        $status = Invoke-WslCapture @('--status')
        if ($status.Code -eq 0) {
            Confirm-Phase 'Update the existing WSL package without changing distributions? Windows may request administrator approval.'
            Invoke-WslAdmin @('--update')
        } else {
            Confirm-Phase 'Enable/install WSL without installing a default distribution? Windows will request administrator approval.'
            Invoke-WslAdmin @('--install', '--no-distribution')
        }
        return
    }
    $wslVersion = [version]$Matches[1]
    $registered = @(Get-WslRegistrations)
    $ubuntu = @(foreach ($entry in $registered) {
        if ($entry.Name -notin @('docker-desktop', 'docker-desktop-data') -and (Test-Ubuntu2404 $entry.Name)) { $entry }
    })
    $compatible = @($ubuntu | Where-Object Generation -eq 2)
    if ($compatible.Count -eq 0 -and $ubuntu.Count -gt 0) {
        $names = $ubuntu.Name -join ', '
        throw "$names uses WSL 1. Back up the distribution and review manual WSL 2 conversion before rerunning."
    }
    $minimum = if ($compatible.Count -gt 0) { [version]'2.1.5' } else { [version]'2.4.10' }
    if ($wslVersion -lt $minimum) {
        Confirm-Phase "Update WSL $wslVersion to meet the requirement ($minimum)? Windows may request administrator approval."
        Invoke-WslAdmin @('--update')
        return
    }
    if ($compatible.Count -gt 1) {
        Write-Host 'Select an existing Ubuntu 24.04 (WSL 2) distribution:'
        for ($i = 0; $i -lt $compatible.Count; $i++) {
            Write-Host ('{0}. {1}' -f ($i + 1), $compatible[$i].Name)
        }
        $choice = 0
        if (-not [int]::TryParse((Read-Host 'Distribution number (Enter to cancel)'), [ref]$choice) -or
            $choice -lt 1 -or $choice -gt $compatible.Count) {
            throw 'No valid Ubuntu distribution was selected. Rerun to choose an existing distribution.'
        }
        $distribution = $compatible[$choice - 1].Name
    } elseif ($compatible.Count -eq 1) {
        $distribution = $compatible[0].Name
    } else {
        $distribution = 'Ubuntu-24.04'
        if ($registered.Name -contains $distribution) {
            throw "$distribution is already registered with an unsupported OS. The existing distribution was preserved."
        }
        Confirm-Phase 'Install Ubuntu 24.04 LTS in WSL?'
        & wsl.exe --install -d $distribution --no-launch
        if ($LASTEXITCODE -ne 0) { throw "Ubuntu installation failed ($LASTEXITCODE). Resolve WSL or reboot prompts, then rerun." }
        $installed = @(Get-WslRegistrations | Where-Object Name -eq $distribution)
        if ($installed.Count -ne 1 -or $installed[0].Generation -ne 2) {
            throw "$distribution is not confirmed as WSL 2. Check wsl --list --verbose and any reboot prompt, then rerun."
        }
        Write-Host 'Create the Ubuntu user in the interactive shell, then type exit to return here.'
        & wsl.exe -d $distribution
        if ($LASTEXITCODE -ne 0) { throw 'Ubuntu startup failed. Finish the installer or reboot, then rerun.' }
        if (-not (Test-Ubuntu2404 $distribution)) { throw "$distribution is not Ubuntu 24.04 LTS." }
    }
    Write-Host "Selected WSL distribution: $distribution (Ubuntu 24.04, WSL 2)"
    $uid = Invoke-WslCapture @('-d', $distribution, '--exec', 'id', '-u')
    if ($uid.Code -ne 0 -or $uid.Text.Trim() -notmatch '^[1-9][0-9]*$') {
        throw "Open $distribution, finish initial user setup and use a normal Ubuntu 24.04 user, then rerun."
    }
    $docker = Find-DockerDesktop
    if (-not $docker) {
        if ($architecture -eq 'arm64') {
            throw 'The official Docker Desktop Arm installer is Early Access. Use a supported existing installation or review the official Windows installation page.'
        }
        if (-not (Install-DockerDesktop $architecture)) { return }
        $docker = Find-DockerDesktop
        if (-not $docker) { throw 'Docker Desktop was not detected after installation. Review its installer output.' }
    }
    if (-not (Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue)) {
        Confirm-Phase 'Start Docker Desktop? Review its license prompt yourself if shown.'
        Start-Process -FilePath $docker
    }
    Write-Host "Docker Desktop may request license acceptance or WSL integration. Enable $distribution under Settings > Resources > WSL Integration."
    $dockerProbe = @'
unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG;
test -S /var/run/docker.sock &&
    timeout 5s docker --host unix:///var/run/docker.sock info >/dev/null &&
    timeout 5s docker --host unix:///var/run/docker.sock compose version >/dev/null
'@
    # PowerShell 5.1 の引数引用と改行変換の影響を避ける。
    $probe = $dockerProbe.Trim() -replace '\s*\r?\n\s*', ' '
    $end = [DateTime]::UtcNow.AddSeconds(90)
    do {
        $ready = Invoke-WslCapture @('-d', $distribution, '--exec', 'bash', '-c', $probe)
        if ($ready.Code -eq 0) {
            Invoke-RepositorySetup $Commit $distribution
            return
        }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $end)
    throw 'Docker Engine or Compose is unavailable in Ubuntu. Finish its license, WSL integration or restart prompt, then rerun.'
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try { Start-LocalInstall $Revision }
    catch { Write-Error $_ -ErrorAction Continue; exit 1 }
}
