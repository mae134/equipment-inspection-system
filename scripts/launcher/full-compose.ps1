param([ValidateSet('setup', 'start', 'stop', 'remove')][string]$Action)

$ErrorActionPreference = 'Stop'
$ownerLabel = 'io.equipment-inspection.launcher.owner'
$projectLabel = 'io.equipment-inspection.launcher.project'
$kinds = 'container', 'network', 'volume', 'image'
$owned = @{}
$stage = 'prepare'
$dockerEndpoint = 'npipe:////./pipe/docker_engine'
$message = '起動用のファイルを確認できませんでした。ZIP をすべて展開してから実行してください。'
$mutex = $null
$locked = $false

function Set-Step($name, $failure) {
    $script:stage = $name
    $script:message = $failure
}
function Invoke-Docker {
    $ErrorActionPreference = 'Continue'
    & docker.exe --host $dockerEndpoint @args 2>$null
}
function Invoke-Compose {
    $compose = @('compose', '--project-directory', $root, '-p', $project, '--env-file', $config,
        '-f', 'compose.full.yaml', '-f', 'scripts/launcher/compose.launcher.yaml')
    Invoke-Docker @compose @args
}
function Get-Resources($kind) {
    $options = @()
    if ($kind -eq 'container') { $options += '-a' }
    if ($kind -ne 'volume') { $options += '--no-trunc' }
    Invoke-Docker $kind ls -q @options @args
    if ($LASTEXITCODE -ne 0) { throw $message }
}
function Get-Exact($kind, $name) {
    if ($kind -eq 'image') { Get-Resources image --filter "reference=$name" }
    else { Get-Resources $kind --filter "name=^/?$name$" }
}
function Confirm-Resources {
    Set-Step ownership 'このフォルダーの環境であることを確認できませんでした。開発担当者にご連絡ください。'
    foreach ($kind in $kinds) {
        $owned[$kind] = @(Get-Resources $kind --filter "label=$ownerLabel=$owner" --filter "label=$projectLabel=$project")
        if ($kind -eq 'image') {
            $found = @(Get-Exact image "$($project):app")
        } else {
            $found = @(Get-Resources $kind --filter "name=$project")
            $found += @(Get-Resources $kind --filter "label=com.docker.compose.project=$project")
        }
        foreach ($item in $found) {
            if ($owned[$kind] -cnotcontains $item) { throw $message }
        }
    }
}
function Confirm-Exclusive {
    Set-Step ownership '別の環境が使用しているか、対象を確認できませんでした。開発担当者にご連絡ください。'
    foreach ($kind in 'network', 'volume') {
        foreach ($target in $owned[$kind]) {
            foreach ($reference in @(Get-Resources container --filter "$kind=$target")) {
                if ($owned.container -cnotcontains $reference) { throw $message }
            }
        }
    }
}
function New-RandomHex($length) {
    $bytes = New-Object byte[] $length
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($bytes) } finally { $random.Dispose() }
    [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
}
function Read-Settings {
    if ((Get-Item -LiteralPath $config -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw $message
    }
    $lines = [IO.File]::ReadAllLines($config)
    if ($lines.Count -ne 5 -or $lines[0] -cne "LOCAL_LAUNCHER_OWNER=$owner" -or
        $lines[1] -cnotmatch '^LOCAL_LAUNCHER_PROJECT=(inspection-[a-f0-9]{32})$') { throw $message }
    $script:project = $Matches[1]
    if ($lines[2] -cnotmatch '^FULL_APP_PORT=([1-9][0-9]{0,4})$' -or [int]$Matches[1] -gt 65535) {
        throw $message
    }
    $script:port = [int]$Matches[1]
    if ($lines[3] -cnotmatch '^FULL_DB_PASSWORD=([a-f0-9]{64})$') { throw $message }
    $script:password = $Matches[1]
    if ($lines[4] -cnotmatch '^LOCAL_LAUNCHER_STATE=(pending|ready|removing)$') { throw $message }
    $script:phase = $Matches[1]
}
function Save-Settings {
    $previousStage, $previousMessage = $stage, $message
    Set-Step settings-write '設定を保存できませんでした。もう一度お試しください。'
    $temporary = "$config.$([Guid]::NewGuid())"
    try {
        [IO.File]::WriteAllLines($temporary, @("LOCAL_LAUNCHER_OWNER=$owner",
            "LOCAL_LAUNCHER_PROJECT=$project", "FULL_APP_PORT=$port",
            "FULL_DB_PASSWORD=$password", "LOCAL_LAUNCHER_STATE=$phase"))
        if ([IO.File]::Exists($config)) {
            [IO.File]::Replace($temporary, $config, [NullString]::Value)
        } else {
            [IO.File]::Move($temporary, $config)
        }
    } finally {
        [IO.File]::Delete($temporary)
    }
    Set-Step $previousStage $previousMessage
}
function Select-Port {
    Set-Step select-port '空いているポートが見つかりませんでした。少し待ってからもう一度お試しください。'
    $containers = @(Get-Resources container --filter "label=$ownerLabel" --filter 'label=com.docker.compose.service=app')
    $bindings = @()
    if ($containers.Count) {
        $bindings = Invoke-Docker container inspect -f '{{range .HostConfig.PortBindings}}{{range .}}{{println .HostIp .HostPort}}{{end}}{{end}}' @containers
        if ($LASTEXITCODE -ne 0) { throw $message }
    }
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        $candidate = Get-Random -Minimum 20000 -Maximum 49000
        if ($candidate -eq $port -or $bindings -contains "127.0.0.1 $candidate") { continue }
        $listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $candidate)
        $listener.ExclusiveAddressUse = $true
        try {
            $listener.Start()
            $script:port = $candidate
            return
        } catch [Net.Sockets.SocketException] {
        } finally {
            $listener.Stop()
        }
    }
    throw $message
}
function Get-DatabaseState {
    Set-Step database-authentication 'データベースに接続できませんでした。開発担当者にご連絡ください。'
    $sql = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'database-state.sql') -Raw
    # The first line carries the configured password through stdin, never as an argument.
    $probe = 'IFS= read -r PGPASSWORD || exit 1; export PGPASSWORD; PGREQUIREAUTH=scram-sha-256 PGCONNECT_TIMEOUT=5 exec psql -X -w -At -v ON_ERROR_STOP=1 -h postgres -U equipment_user -d equipment_inspection'
    $result = & {
        $ErrorActionPreference = 'Continue'
        ($password + [char]10 + $sql) | & docker.exe --host $dockerEndpoint exec -i "$project-postgres-1" sh -c $probe 2>$null
    }
    if ($LASTEXITCODE -ne 0) { throw $message }
    if ($result -eq 'interrupted') {
        Set-Step database-interrupted '前回のセットアップが中断されています。開発担当者にご連絡ください。'
        throw $message
    }
    Set-Step database-state '保存済みデータの状態を確認できませんでした。開発担当者にご連絡ください。'
    if ($result -ne 'empty' -and $result -ne 'existing') { throw $message }
    return $result
}
function Confirm-Prepared {
    Set-Step prepared-resources 'セットアップ済みの環境に不足があります。開発担当者にご連絡ください。'
    if (-not (Get-Exact container "$project-postgres-1") -or
        -not (Get-Exact network "$($project)_default") -or
        -not (Get-Exact volume "$($project)_postgres-data") -or
        -not (Get-Exact image "$($project):app")) { throw $message }
}
function Initialize-App($policy) {
    Set-Step prepare-app 'アプリケーションの起動準備に失敗しました。開発担当者にご連絡ください。'
    Invoke-Compose up --no-start --no-deps --no-build --pull never $policy app | Out-Null
    if ($LASTEXITCODE -ne 0) { throw $message }
}
function Initialize-Environment {
    if ($phase -eq 'ready') {
        Confirm-Prepared
        Set-Step prepared-resources 'アプリケーションの準備状態を確認できませんでした。起動をお試しください。'
        if (-not (Get-Exact container "$project-app-1")) { throw $message }
        return
    }
    Set-Step setup-database 'データベースの準備に失敗しました。インターネット接続を確認してから、セットアップをお試しください。'
    Write-Host 'データベースを準備しています…'
    Invoke-Compose up -d --no-recreate --wait --wait-timeout 90 postgres | Out-Null
    if ($LASTEXITCODE -ne 0) { throw $message }
    $dbState = Get-DatabaseState
    Set-Step build-image 'アプリケーションの準備に失敗しました。インターネット接続を確認してから、セットアップをお試しください。'
    if (-not (Get-Exact image "$($project):app")) {
        Write-Host 'アプリケーションを準備しています。数分かかることがあります…'
        Invoke-Compose build app | Out-Null
        if ($LASTEXITCODE -ne 0) { throw $message }
    }
    if ($dbState -eq 'empty') {
        Set-Step initialize-database '初回データの準備に失敗しました。開発担当者にご連絡ください。'
        Write-Host '初回のデータを準備しています…'
        $init = @('--spring.main.web-application-type=none', '--spring.jpa.hibernate.ddl-auto=update',
            '--app.init.require-empty=true')
        Invoke-Compose run --rm --no-deps -T app @init | Out-Null
        if ($LASTEXITCODE -ne 0 -or (Get-DatabaseState) -ne 'existing') { throw $message }
    }
    Initialize-App --no-recreate
    Set-Step finish-setup 'セットアップの終了処理に失敗しました。もう一度お試しください。'
    Invoke-Compose stop postgres | Out-Null
    if ($LASTEXITCODE -ne 0) { throw $message }
    $script:phase = 'ready'
    Save-Settings
}
function Start-Environment {
    Confirm-Prepared
    Set-Step start-database 'データベースを起動できませんでした。開発担当者にご連絡ください。'
    Write-Host 'アプリケーションを起動しています…'
    Invoke-Compose start --wait --wait-timeout 90 postgres | Out-Null
    if ($LASTEXITCODE -ne 0) { throw $message }
    if ((Get-DatabaseState) -ne 'existing') { throw $message }
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        $endpoint = "127.0.0.1:$port"
        $binding = Invoke-Docker container inspect -f '{{range .HostConfig.PortBindings}}{{range .}}{{.HostIp}}:{{.HostPort}}{{end}}{{end}}' "$project-app-1"
        if ($binding -cne $endpoint) {
            Set-Step port-configuration '起動済みのアプリケーションの設定が変更されています。開発担当者にご連絡ください。'
            if ((Invoke-Docker container inspect -f '{{.State.Running}}' "$project-app-1") -eq 'true') {
                throw $message
            }
            Initialize-App --force-recreate
        }
        Set-Step start-app 'アプリケーションを起動できませんでした。開発担当者にご連絡ください。'
        $output = & {
            $ErrorActionPreference = 'Continue'
            & docker.exe --host $dockerEndpoint container start "$project-app-1" 2>&1
        }
        if ($LASTEXITCODE -eq 0) { break }
        if (($output -join ' ') -notmatch 'address already in use|port is already allocated|ports are not available') {
            throw $message
        }
        Set-Step port-conflict '空いているポートを確保できませんでした。もう一度お試しください。'
        if ($attempt -eq 4) { throw $message }
        Write-Host '使用できるポートに切り替えています…'
        Select-Port
        Save-Settings
    }
    Set-Step readiness 'ログイン画面を表示できませんでした。開発担当者にご連絡ください。'
    $url = "http://$endpoint/login"
    $deadline = [DateTime]::UtcNow.AddSeconds(120)
    do {
        if ((Invoke-Docker port "$project-app-1" 8080/tcp) -ne $endpoint) { throw $message }
        $status = $null
        try {
            $status = (Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 2 -MaximumRedirection 0).StatusCode
        } catch { }
        if ($status -eq 200) {
            Write-Host "起動しました。ログイン画面 $url"
            Set-Step browser "ブラウザーを開けませんでした。次のアドレスを開いてください。 $url"
            Start-Process $url
            return
        }
        Start-Sleep -Seconds 1
    } until ([DateTime]::UtcNow -ge $deadline)
    throw $message
}
function Remove-Environment {
    Write-Host 'このフォルダー専用の環境と登録データを完全に削除します。削除したデータは元に戻せません。'
    if ((Read-Host '削除する場合は y を入力してください [y/N]') -ne 'y') {
        Write-Host '削除を取り消しました。'
        return
    }
    Confirm-Resources
    Confirm-Exclusive
    Write-Host 'このフォルダーの環境を削除しています…'
    $removeFailure = '削除を完了できませんでした。もう一度削除を実行してください。'
    Set-Step remove-containers $removeFailure
    $script:phase = 'removing'
    Save-Settings
    foreach ($target in $owned.container) {
        Invoke-Docker container stop $target | Out-Null
        if ($LASTEXITCODE -ne 0) { throw $message }
        Invoke-Docker container rm $target | Out-Null
        if ($LASTEXITCODE -ne 0) { throw $message }
    }
    foreach ($kind in 'network', 'volume') {
        Set-Step "remove-$kind" $removeFailure
        foreach ($target in $owned[$kind]) {
            if ($kind -eq 'volume') {
                $volume = Get-Resources volume --filter "name=^$target$" --filter "label=$ownerLabel=$owner" --filter "label=$projectLabel=$project"
                if ($volume -cne $target) { throw $message }
            }
            Invoke-Docker $kind rm $target | Out-Null
            if ($LASTEXITCODE -ne 0) { throw $message }
        }
    }
    Set-Step remove-image $removeFailure
    $image = Get-Exact image "$($project):app"
    if ($image) {
        $references = Get-Resources container --filter "ancestor=$image"
        $imageNames = @(Invoke-Docker image inspect -f '{{range .RepoTags}}{{println .}}{{end}}{{range .RepoDigests}}{{println .}}{{end}}' $image |
            Where-Object { $_ })
        if ($LASTEXITCODE -ne 0) { throw $message }
        # Docker Desktop's local image store can add a digest in the dedicated repository.
        $foreignNames = $imageNames -cnotmatch "^$project(:app|@sha256:[a-f0-9]{64})$"
        if (-not $references -and $imageNames[0] -ceq "$($project):app" -and -not $foreignNames) {
            if ($owned.image -cnotcontains $image) { throw $message }
            Invoke-Docker image rm --no-prune $image | Out-Null
            if ($LASTEXITCODE -ne 0) { throw $message }
        }
    }
    Set-Step remove-settings $removeFailure
    [IO.File]::Delete($diagnostic)
    [IO.File]::Delete($config)
    Write-Host 'このフォルダーの環境を削除しました。'
}

try {
    Set-Location -LiteralPath (Join-Path $PSScriptRoot '../..')
    $root = $PWD.ProviderPath
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $owner = [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(
            'windows:' + $root.ToUpperInvariant()))).Replace('-', '').ToLowerInvariant()
    } finally {
        $hash.Dispose()
    }
    $config = Join-Path $root ".env.launcher.$owner"
    $diagnostic = "$config.log"
    $mutex = New-Object Threading.Mutex($false, "Global\equipment-inspection-$owner")
    Set-Step lock 'このフォルダーで別の操作が進行中です。完了してからお試しください。'
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw $message }
    foreach ($entry in Get-ChildItem Env:) {
        if ($entry.Name -like 'COMPOSE_*') { [Environment]::SetEnvironmentVariable($entry.Name, $null) }
    }
    foreach ($name in 'FULL_DB_PASSWORD', 'FULL_APP_PORT', 'APP_SEED_DEMO_DATA',
            'LOCAL_LAUNCHER_OWNER', 'LOCAL_LAUNCHER_PROJECT', 'LOCAL_LAUNCHER_STATE') {
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    $env:COMPOSE_REMOVE_ORPHANS = 'false'
    foreach ($name in 'DOCKER_HOST', 'DOCKER_CONTEXT', 'DOCKER_CONFIG', 'DOCKER_TLS',
            'DOCKER_TLS_VERIFY', 'DOCKER_CERT_PATH', 'BUILDKIT_HOST', 'BUILDX_CONFIG') {
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    $env:BUILDX_BUILDER = 'default'
    $phase = 'new'
    if (Test-Path -LiteralPath $config) {
        Set-Step settings 'このフォルダーの設定を確認できませんでした。開発担当者にご連絡ください。'
        Read-Settings
    }
    if ($Action -eq 'start' -and $phase -ne 'ready') {
        Set-Step setup-required '先に setup-local-environment.bat をダブルクリックしてください。'
        if ($phase -eq 'removing') {
            Set-Step removal-incomplete '削除が途中です。削除ランチャーをもう一度実行してください。'
        }
        throw $message
    }
    Write-Host 'Docker を確認しています…'
    Set-Step docker 'Docker Desktop を起動してから、もう一度お試しください。'
    if (-not (Get-Command docker.exe -ErrorAction SilentlyContinue)) {
        $dockerBin = Join-Path $env:ProgramFiles 'Docker/Docker/resources/bin'
        if (-not (Test-Path -LiteralPath (Join-Path $dockerBin 'docker.exe'))) { throw $message }
        $env:Path = "$dockerBin;$env:Path"
    }
    Set-Step docker-endpoint 'ローカル Docker の接続先を確認できませんでした。Docker Desktop のインストールと設定を確認してください。'
    $endpoint = & docker.exe --context default context inspect default --format '{{.Endpoints.docker.Host}}' 2>$null
    if ($LASTEXITCODE -ne 0) { throw $message }
    Set-Step docker-endpoint 'このランチャーは Windows 上の Docker Desktop のローカル接続先（docker_engine）にのみ対応しています。'
    if ($endpoint -cne $dockerEndpoint) { throw $message }
    Set-Step docker 'Docker Desktop を起動してから、もう一度お試しください。'
    $engine = Invoke-Docker info --format '{{.OSType}} {{.ServerVersion}}'
    if ($LASTEXITCODE -ne 0) { throw $message }
    Set-Step docker-version '対応する Docker Desktop が必要です。開発者向けガイドを確認してください。'
    if ($engine -notmatch '^linux\s([0-9]+)\.' -or [int]$Matches[1] -lt 28 -or
        -not (Invoke-Docker compose start --help | Select-String -SimpleMatch '--wait-timeout')) {
        throw $message
    }
    if ($phase -eq 'new') {
        Set-Step find-existing 'このフォルダーの環境が見つかりましたが設定がありません。開発担当者にご連絡ください。'
        foreach ($kind in 'container', 'network', 'volume') {
            if (Get-Resources $kind --filter "label=$ownerLabel=$owner") { throw $message }
        }
        if ($Action -ne 'setup') {
            Write-Host 'このフォルダーに稼働中の環境はありません。'
            exit 0
        }
        Set-Step create-settings 'セットアップの設定を生成できませんでした。'
        $project = "inspection-$(New-RandomHex 16)"
        $password = New-RandomHex 32
        Select-Port
        Confirm-Resources
        $phase = 'pending'
        Save-Settings
    }
    if ($phase -eq 'removing' -and $Action -ne 'remove') {
        Set-Step removal-incomplete '削除が途中です。削除ランチャーをもう一度実行してください。'
        throw $message
    }
    Confirm-Resources
    if ($Action -ne 'stop') { Confirm-Exclusive }
    switch ($Action) {
        'setup' {
            Initialize-Environment
            Write-Host 'セットアップが完了しました。start-local-environment.bat をダブルクリックしてください。'
        }
        'start' { Start-Environment }
        'stop' {
            Set-Step stop '停止できませんでした。もう一度お試しください。'
            Invoke-Compose stop | Out-Null
            if ($LASTEXITCODE -ne 0) { throw $message }
            Write-Host '停止しました。登録データは次回も使えます。'
        }
        'remove' { Remove-Environment }
    }
} catch {
    try {
        if ($locked -and $config -and [IO.File]::Exists($config) -and (
            -not (Test-Path -LiteralPath $diagnostic) -or
            -not ((Get-Item -LiteralPath $diagnostic -Force).Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            [IO.File]::AppendAllText($diagnostic, "$([DateTime]::UtcNow.ToString('o')) $Action $stage" + [Environment]::NewLine)
        }
    } catch { }
    [Console]::Error.WriteLine("エラー: $message")
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
