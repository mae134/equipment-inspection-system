#!/usr/bin/env bash
set +ax
set -euo pipefail
umask 077
CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$(pwd -P)
action=$1
stage=prepare
readonly docker_endpoint=unix:///var/run/docker.sock
owner_label=io.equipment-inspection.launcher.owner
project_label=io.equipment-inspection.launcher.project
binding_format='{{range .HostConfig.PortBindings}}{{range .}}{{println .HostIp .HostPort}}{{end}}{{end}}'
kinds=(container network volume image)
declare -A owned

fail() {
  if [[ -n ${config:-} && -f $config && ! -L $config && ! -L $diagnostic ]]; then
    printf '%s %s %s\n' "$(date -u +%FT%TZ)" "$action" "$stage" >> "$diagnostic" || :
  fi
  printf 'エラー: %s\n' "$*" >&2
  exit 1
}

docker_local() { docker --host "$docker_endpoint" "$@"; }
compose() {
  docker_local compose --project-directory "$root" -p "$project" --env-file "$config" \
    -f compose.full.yaml -f scripts/launcher/compose.launcher.yaml "$@"
}
resources() {
  local kind=$1
  shift
  local extra=()
  if [[ $kind == container ]]; then extra=(-a --no-trunc); fi
  if [[ $kind == image || $kind == network ]]; then extra=(--no-trunc); fi
  docker_local "$kind" ls -q "${extra[@]}" "$@" 2>/dev/null
}

# Both Compose-selected resources and collisions with its generated names must be owned.
contains_all() {
  local item
  while IFS= read -r item; do
    [[ -z $item || $'\n'$1$'\n' == *$'\n'$item$'\n'* ]] || return 1
  done <<< "$2"
}
verify_resources() {
  local kind named labelled
  for kind in "${kinds[@]}"; do
    owned[$kind]=$(resources "$kind" --filter "label=$owner_label=$owner" --filter "label=$project_label=$project") || return 1
    if [[ $kind == image ]]; then
      named=$(resources image --filter "reference=$project:app") || return 1
      contains_all "${owned[image]}" "$named" || return 1
    else
      named=$(resources "$kind" --filter "name=$project") || return 1
      labelled=$(resources "$kind" --filter "label=com.docker.compose.project=$project") || return 1
      contains_all "${owned[$kind]}" "$named"$'\n'"$labelled" || return 1
    fi
  done
}
require_owned() {
  stage=ownership
  verify_resources || fail 'このフォルダーの環境であることを確認できませんでした。開発担当者にご連絡ください。'
}
exact() {
  if [[ $1 == image ]]; then
    resources image --filter "reference=$2"
  else
    resources "$1" --filter "name=^/?$2$"
  fi
}
# The batch and shell versions use the same five-line, data-only file format.
read_settings() {
  local lines
  [[ -f $config && ! -L $config ]] || return 1
  mapfile -t lines < "$config" || return 1
  [[ ${#lines[@]} == 5 && ${lines[0]} == "LOCAL_LAUNCHER_OWNER=$owner" &&
     ${lines[1]} =~ ^LOCAL_LAUNCHER_PROJECT=(inspection-[a-f0-9]{32})$ ]] || return 1
  project=${BASH_REMATCH[1]}
  [[ ${lines[2]} =~ ^FULL_APP_PORT=([1-9][0-9]{0,4})$ ]] || return 1
  port=${BASH_REMATCH[1]}
  (( port <= 65535 )) || return 1
  [[ ${lines[3]} =~ ^FULL_DB_PASSWORD=([a-f0-9]{64})$ ]] || return 1
  password=${BASH_REMATCH[1]}
  [[ ${lines[4]} =~ ^LOCAL_LAUNCHER_STATE=(pending|ready|removing)$ ]] || return 1
  phase=${BASH_REMATCH[1]}
}
write_settings() {
  local temp previous_stage=$stage
  stage=settings-write
  temp=$(mktemp "$config.XXXXXXXX") || fail '設定を保存できませんでした。'
  if ! printf '%s\n' "LOCAL_LAUNCHER_OWNER=$owner" "LOCAL_LAUNCHER_PROJECT=$project" \
      "FULL_APP_PORT=$port" "FULL_DB_PASSWORD=$password" "LOCAL_LAUNCHER_STATE=$phase" > "$temp" ||
     ! mv -fT -- "$temp" "$config"; then
    rm -f -- "$temp"
    fail '設定を保存できませんでした。'
  fi
  stage=$previous_stage
}
choose_port() {
  local candidate attempt ids bindings=''
  local containers=()
  stage=select-port
  ids=$(resources container --filter "label=$owner_label" --filter 'label=com.docker.compose.service=app') ||
    fail '空いているポートを確認できませんでした。'
  if [[ -n $ids ]]; then
    mapfile -t containers <<< "$ids"
    bindings=$(docker_local container inspect -f "$binding_format" "${containers[@]}" 2>/dev/null) ||
      fail '空いているポートを確認できませんでした。'
  fi
  for ((attempt=0; attempt<40; attempt++)); do
    candidate=$((20000 + RANDOM % 29000))
    if [[ $candidate != "${port:-}" ]] &&
       ! contains_all "$bindings" "127.0.0.1 $candidate" &&
       ! ( : < "/dev/tcp/127.0.0.1/$candidate" ) 2>/dev/null; then
      port=$candidate
      return 0
    fi
  done
  fail '空いているポートが見つかりませんでした。少し待ってからもう一度お試しください。'
}
probe_database() {
  # The first line carries the configured password through stdin, never as an argument.
  # shellcheck disable=SC2016
  { printf '%s\n' "$password"; cat scripts/launcher/database-state.sql; } |
    docker_local exec -i "$project-postgres-1" sh -c 'IFS= read -r PGPASSWORD || exit 1; export PGPASSWORD; PGREQUIREAUTH=scram-sha-256 PGCONNECT_TIMEOUT=5 exec psql -X -w -At -v ON_ERROR_STOP=1 -h postgres -U equipment_user -d equipment_inspection' 2>/dev/null
}
database_state() {
  stage=database-authentication
  db_state=$(probe_database) || fail 'データベースに接続できませんでした。開発担当者にご連絡ください。'
  stage="database-$db_state"
  case "$db_state" in
    interrupted) fail '前回のセットアップが中断されています。開発担当者にご連絡ください。' ;;
    ambiguous) fail '保存済みデータの状態を確認できませんでした。開発担当者にご連絡ください。' ;;
    empty|existing) ;;
    *) stage=database-state; fail '保存済みデータの状態を確認できませんでした。' ;;
  esac
}
check_prepared() {
  stage=prepared-resources
  local kind name found
  while read -r kind name; do
    found=$(exact "$kind" "$name") || fail 'セットアップの状態を確認できませんでした。'
    [[ -n $found ]] || fail 'セットアップ済みの環境に不足があります。開発担当者にご連絡ください。'
  done <<LIST
container $project-postgres-1
network ${project}_default
volume ${project}_postgres-data
image $project:app
LIST
}
prepare_app() {
  compose up --no-start --no-deps --no-build --pull never "$1" app >/dev/null 2>&1 ||
    fail 'アプリケーションの起動準備に失敗しました。開発担当者にご連絡ください。'
}
setup_environment() {
  if [[ $phase == ready ]]; then
    check_prepared
    local app
    app=$(exact container "$project-app-1") || fail 'セットアップの状態を確認できませんでした。'
    [[ -n $app ]] || fail 'アプリケーションの準備状態を確認できませんでした。起動をお試しください。'
    return
  fi
  stage=setup-database
  printf 'データベースを準備しています…\n'
  compose up -d --no-recreate --wait --wait-timeout 90 postgres >/dev/null 2>&1 ||
    fail 'データベースの準備に失敗しました。インターネット接続を確認してから、セットアップをお試しください。'
  database_state
  stage=build-image
  local image
  image=$(exact image "$project:app") || fail 'アプリケーションの準備状態を確認できませんでした。'
  if [[ -z $image ]]; then
    printf 'アプリケーションを準備しています。数分かかることがあります…\n'
    compose build app >/dev/null 2>&1 ||
      fail 'アプリケーションの準備に失敗しました。インターネット接続を確認してから、セットアップをお試しください。'
  fi
  if [[ $db_state == empty ]]; then
    stage=initialize-database
    printf '初回のデータを準備しています…\n'
    compose run --rm --no-deps -T app --spring.main.web-application-type=none \
      --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true </dev/null >/dev/null 2>&1 ||
      fail '初回データの準備に失敗しました。開発担当者にご連絡ください。'
    database_state
    [[ $db_state == existing ]] || fail '初回データの準備を確認できませんでした。'
  fi
  stage=prepare-app
  prepare_app --no-recreate
  compose stop postgres >/dev/null 2>&1 || fail 'セットアップの終了処理に失敗しました。もう一度お試しください。'
  phase=ready
  write_settings
}
start_environment() {
  check_prepared
  stage=start-database
  printf 'アプリケーションを起動しています…\n'
  compose start --wait --wait-timeout 90 postgres >/dev/null 2>&1 ||
    fail 'データベースを起動できませんでした。開発担当者にご連絡ください。'
  database_state
  [[ $db_state == existing ]] || fail 'セットアップ済みのデータが見つかりませんでした。開発担当者にご連絡ください。'
  stage=start-app
  local attempt endpoint binding output url deadline
  for ((attempt=0; attempt<5; attempt++)); do
    endpoint="127.0.0.1:$port"
    binding=$(docker_local container inspect -f '{{range .HostConfig.PortBindings}}{{range .}}{{.HostIp}}:{{.HostPort}}{{end}}{{end}}' "$project-app-1" 2>/dev/null) || binding=
    if [[ $binding != "$endpoint" ]]; then
      [[ $(docker_local container inspect -f '{{.State.Running}}' "$project-app-1" 2>/dev/null) != true ]] ||
        fail '起動済みのアプリケーションの設定が変更されています。開発担当者にご連絡ください。'
      prepare_app --force-recreate
    fi
    if output=$(docker_local container start "$project-app-1" 2>&1); then
      break
    fi
    if [[ $output != *'address already in use'* && $output != *'port is already allocated'* &&
          $output != *'ports are not available'* && $output != *'Ports are not available'* ]]; then
      fail 'アプリケーションを起動できませんでした。開発担当者にご連絡ください。'
    fi
    stage="port-conflict"
    if (( attempt == 4 )); then fail '空いているポートを確保できませんでした。もう一度お試しください。'; fi
    printf '使用できるポートに切り替えています…\n'
    choose_port
    write_settings
  done
  stage=readiness
  url="http://$endpoint/login"
  deadline=$((SECONDS + 120))
  while (( SECONDS < deadline )); do
    [[ $(docker_local port "$project-app-1" 8080/tcp 2>/dev/null) == "$endpoint" ]] ||
      fail 'アプリケーションの起動が中断しました。開発担当者にご連絡ください。'
    if [[ $(curl -q --noproxy '*' -s --max-time 2 -o /dev/null -w '%{http_code}' "$url") == 200 ]]; then
      printf '起動しました。ログイン画面 %s\n' "$url"
      return
    fi
    sleep 1
  done
  fail 'ログイン画面を表示できませんでした。開発担当者にご連絡ください。'
}
verify_exclusive() {
  local kind target references
  for kind in network volume; do
    while IFS= read -r target; do
      [[ -n $target ]] || continue
      references=$(resources container --filter "$kind=$target") ||
        fail '削除対象を確認できませんでした。開発担当者にご連絡ください。'
      contains_all "${owned[container]}" "$references" ||
        fail '別の環境が使用しているため削除できません。開発担当者にご連絡ください。'
    done <<< "${owned[$kind]}"
  done
}
remove_environment() {
  verify_exclusive
  printf 'このフォルダー専用の環境と登録データを完全に削除します。削除したデータは元に戻せません。\n'
  local answer kind target image references image_names volume
  if ! IFS= read -r -p '削除する場合は y を入力してください [y/N] ' answer || [[ $answer != [yY] ]]; then
    printf '削除を取り消しました。\n'
    return
  fi
  require_owned
  verify_exclusive
  printf 'このフォルダーの環境を削除しています…\n'
  stage=remove-containers
  phase=removing
  write_settings
  while IFS= read -r target; do
    [[ -n $target ]] || continue
    if ! docker_local container stop "$target" >/dev/null 2>&1 ||
       ! docker_local container rm "$target" >/dev/null 2>&1; then
      fail '削除を完了できませんでした。もう一度削除を実行してください。'
    fi
  done <<< "${owned[container]}"
  for kind in network volume; do
    stage="remove-$kind"
    while IFS= read -r target; do
      [[ -n $target ]] || continue
      if [[ $kind == volume ]]; then
        volume=$(resources volume --filter "name=^$target$" --filter "label=$owner_label=$owner" \
          --filter "label=$project_label=$project") || fail '削除対象を再確認できませんでした。'
        [[ $volume == "$target" ]] || fail '削除対象が変更されました。開発担当者にご連絡ください。'
      fi
      docker_local "$kind" rm "$target" >/dev/null 2>&1 ||
        fail '削除を完了できませんでした。もう一度削除を実行してください。'
    done <<< "${owned[$kind]}"
  done
  stage=remove-image
  image=$(exact image "$project:app") || fail '削除を完了できませんでした。もう一度お試しください。'
  if [[ -n $image ]]; then
    references=$(resources container --filter "ancestor=$image") || fail 'イメージの使用状態を確認できませんでした。'
    image_names=$(docker_local image inspect -f '{{range .RepoTags}}{{println .}}{{end}}{{range .RepoDigests}}{{println .}}{{end}}' "$image" 2>/dev/null) ||
      fail 'イメージの使用状態を確認できませんでした。'
    # Docker Desktop's local image store can add a digest in the dedicated repository.
    if [[ -z $references && ${image_names%%$'\n'*} == "$project:app" ]] &&
       ! grep -Eqv "^$project(:app|@sha256:[a-f0-9]{64})$" <<< "$image_names"; then
      if ! contains_all "${owned[image]}" "$image" ||
         ! docker_local image rm --no-prune "$image" >/dev/null 2>&1; then
        fail '削除を完了できませんでした。もう一度削除を実行してください。'
      fi
    fi
  fi
  stage=remove-settings
  rm -f -- "$diagnostic" "$config" || fail '設定を削除できませんでした。もう一度削除を実行してください。'
  printf 'このフォルダーの環境を削除しました。\n'
}

if ! command -v flock >/dev/null || ! command -v sha256sum >/dev/null; then
  fail 'この環境でランチャーを実行できませんでした。開発担当者にご連絡ください。'
fi
owner=$(printf '%s' "linux:$root" | sha256sum)
owner=${owner%% *}
config="$root/.env.launcher.$owner"
diagnostic="$config.log"
exec 9<"$root"
flock -n 9 || fail 'このフォルダーで別の操作が進行中です。完了してからお試しください。'
unset FULL_DB_PASSWORD FULL_APP_PORT APP_SEED_DEMO_DATA LOCAL_LAUNCHER_OWNER LOCAL_LAUNCHER_PROJECT LOCAL_LAUNCHER_STATE
for variable in "${!COMPOSE_@}"; do unset "$variable"; done
export COMPOSE_REMOVE_ORPHANS=false
unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH
unset BUILDKIT_HOST BUILDX_CONFIG
export BUILDX_BUILDER=default
if [[ -e $config || -L $config ]]; then
  stage=settings
  read_settings || fail 'このフォルダーの設定を確認できませんでした。開発担当者にご連絡ください。'
else
  phase=new
fi
if [[ $action == start && $phase != ready ]]; then
  if [[ $phase == removing ]]; then fail '削除が途中です。削除ランチャーをもう一度実行してください。'; fi
  fail '先に setup-local-environment.sh を実行してください。'
fi
printf 'Docker を確認しています…\n'
stage=docker-endpoint
endpoint=$(docker --context default context inspect default --format '{{.Endpoints.docker.Host}}' 2>/dev/null) ||
  fail 'ローカル Docker の接続先を確認できませんでした。Docker のインストールと設定を確認してください。'
[[ $endpoint == "$docker_endpoint" ]] ||
  fail 'このランチャーは /var/run/docker.sock のローカル Docker にのみ対応しています。'
stage=docker
engine=$(docker_local info --format '{{.OSType}} {{.ServerVersion}}' 2>/dev/null) ||
  fail 'Docker を起動してから、もう一度お試しください。'
if [[ ! $engine =~ ^linux[[:space:]]([0-9]+)\. ]] || (( BASH_REMATCH[1] < 28 )) ||
   ! docker_local compose start --help 2>/dev/null | awk '/--wait-timeout/ {found=1} END {exit !found}'; then
  fail '対応する Docker と Docker Compose が必要です。開発者向けガイドを確認してください。'
fi
if [[ $phase == new ]]; then
  stage=find-existing
  for kind in container network volume; do
    result=$(resources "$kind" --filter "label=$owner_label=$owner") ||
      fail 'このフォルダーの環境を確認できませんでした。'
    [[ -z $result ]] || fail 'このフォルダーの環境が見つかりましたが設定がありません。開発担当者にご連絡ください。'
  done
  if [[ $action != setup ]]; then
    printf 'このフォルダーに稼働中の環境はありません。\n'
    exit 0
  fi
  stage=create-settings
  project="inspection-$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')"
  password=$(od -An -N32 -tx1 /dev/urandom | tr -d '[:space:]')
  [[ $project =~ ^inspection-[a-f0-9]{32}$ && $password =~ ^[a-f0-9]{64}$ ]] ||
    fail 'セットアップの設定を生成できませんでした。'
  choose_port
  require_owned
  phase=pending
  write_settings
fi
if [[ $phase == removing && $action != remove ]]; then
  fail '削除が途中です。削除ランチャーをもう一度実行してください。'
fi
require_owned
if [[ $action == setup || $action == start ]]; then verify_exclusive; fi
case "$action" in
  setup)
    setup_environment
    printf 'セットアップが完了しました。start-local-environment.sh を実行してください。\n'
    ;;
  start)
    command -v curl >/dev/null || fail 'ログイン画面の確認に必要な curl が見つかりません。'
    start_environment
    ;;
  stop)
    stage=stop
    compose stop >/dev/null 2>&1 || fail '停止できませんでした。もう一度お試しください。'
    printf '停止しました。登録データは次回も使えます。\n'
    ;;
  remove) remove_environment ;;
esac
