#!/usr/bin/env bash

set +ax
set -euo pipefail

root="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
# shellcheck source=scripts/lib/local.sh
source "$root/scripts/lib/local.sh"
unset project docker_timeout db_password
[[ $# == 0 && $EUID != 0 && -t 0 ]] || fail 'Run scripts/setup-local.sh as a normal user in Ubuntu.'
for tool in docker flock timeout ss awk netstat.exe od tr sed mktemp ln; do
  command -v "$tool" >/dev/null || fail "Missing $tool. Run scripts/install-local.sh or restore Windows interoperability."
done
lock_checkout
# 同名プロジェクトの確認と作成を、別チェックアウトのセットアップとも直列化する。
exec 8</tmp
flock -n 8 || fail 'Another local setup is checking Docker projects. Retry shortly.'
check_docker_context
docker_local info --format '{{.ServerVersion}}' >/dev/null 2>&1 ||
  fail 'Start Docker Desktop and enable WSL integration for this Ubuntu distribution.'

set_compose_project
volume="${project}_postgres-data"
ids=$(docker_local ps -aq --filter "label=com.docker.compose.project=$project") ||
  fail 'Could not inventory existing Compose containers.'
volumes=$(docker_local volume ls -q) || fail 'Could not inventory existing Docker volumes.'
has_volume=false
if port_listens "$volumes" "$volume"; then
  has_volume=true
  labels=$(docker_local volume inspect --format '{{index .Labels "com.docker.compose.project"}}|{{index .Labels "com.docker.compose.volume"}}' "$volume") ||
    fail 'Could not inspect the existing volume.'
  [[ $labels == "$project|postgres-data" ]] || fail 'A Docker volume with the expected name belongs to another project.'
fi

owner=false
if [[ -n $ids ]]; then
  [[ $ids =~ ^[a-f0-9]{12,64}$ ]] || fail 'Multiple containers use this Compose project name. Resolve the collision manually.'
  labels=$(docker_local inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}|{{index .Config.Labels "com.docker.compose.project.config_files"}}|{{index .Config.Labels "com.docker.compose.service"}}' "$ids") ||
    fail 'Could not inspect the existing Compose container.'
  mount=$(docker_local inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Type}}|{{.Name}}{{end}}{{end}}' "$ids") ||
    fail 'Could not verify the existing PostgreSQL mount.'
  [[ $labels == "$root|$root/compose.yaml|postgres" && $mount == "volume|$volume" && $has_volume == true ]] ||
    fail 'The existing container or volume cannot be attributed to this checkout. Preserve it and see the recovery guide.'
  owner=true
fi

new_env=false
if [[ -e .env || -L .env ]]; then
  read_local_env
else
  [[ $has_volume == false ]] || fail 'Existing volume without .env. Recover its original configuration before starting.'
  [[ -f .env.example && -r .env.example ]] || fail 'The checkout is missing .env.example.'
  new_env=true
fi
[[ $has_volume == false || $owner == true ]] ||
  fail 'Existing volume has no container proving ownership. Preserve it and consult the technical guide.'

linux_ports=$(linux_listeners) || fail 'Could not inspect WSL TCP listeners.'
# 状態列の言語に依存せず、Windows の TCP ローカルポートを保守的に除外する。
windows_ports=$(timeout 15s netstat.exe -ano </dev/null 2>/dev/null |
  awk '$1 == "TCP" && $2 ~ /:[0-9]+$/ { sub(/^.*:/, "", $2); print $2 }') ||
  fail 'Could not inspect Windows TCP listeners. Check WSL interoperability or use the manual guide.'
ports="$linux_ports"$'\n'"$windows_ports"
find_port() {
  local candidate
  for ((candidate=$1; candidate < $1 + 50; candidate++)); do
    if [[ $candidate != "${2:-}" ]] && ! port_listens "$ports" "$candidate"; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  return 1
}
if [[ $new_env == true ]]; then
  db_port=$(find_port 5433) || fail 'No free database port in 5433–5482.'
  http_port=$(find_port 8080 "$db_port") || fail 'No free application port in 8080–8129.'
else
  if port_listens "$ports" "$http_port"; then
    fail "HTTP port $http_port is occupied. Stop its owner or edit LOCAL_HTTP_PORT deliberately."
  fi
  if [[ $owner == true ]]; then
    published=$(docker_local inspect --format '{{with index .HostConfig.PortBindings "5432/tcp"}}{{range .}}{{.HostIp}}:{{.HostPort}}{{end}}{{end}}' "$ids") ||
      fail 'Could not verify the existing PostgreSQL binding.'
    [[ $published == "127.0.0.1:$db_port" ]] ||
      fail 'The container binding differs from .env. Review the technical guide before changing it.'
    running=$(docker_local inspect --format '{{.State.Running}}' "$ids") || fail 'Could not verify container state.'
  else
    running=false
  fi
  if [[ $running != true ]] && port_listens "$ports" "$db_port"; then
    fail "DB port $db_port is occupied. Stop its owner or review the existing configuration."
  fi
fi

printf 'Checkout: %s\nCompose project: %s\nLoopback DB port: %s; HTTP port: %s\n' "$root" "$project" "$db_port" "$http_port"
if [[ $new_env == true ]]; then
  printf 'Create .env with a random DB password and enable initial synthetic data.\n'
else
  printf 'Reuse the existing .env and preserve its contents.\n'
fi
printf 'Start only PostgreSQL and then build/start the application. Existing containers and volumes are preserved.\n'
consent 'Proceed with local setup?'
if [[ $new_env == true ]]; then
  umask 077
  db_password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n') || fail 'Could not generate a local password.'
  [[ $db_password =~ ^[a-f0-9]{48}$ ]] || fail 'Could not generate a local password.'
  temporary=$(mktemp .env.setup.XXXXXXXX) || fail 'Could not create a private local configuration.'
  trap 'unlink "$temporary"' EXIT
  sed -e '/^DB_PASSWORD=/d' -e '/^#\? *LOCAL_DB_PORT=/d' \
    -e '/^#\? *LOCAL_HTTP_PORT=/d' -e '/^#\? *APP_SEED_DEMO_DATA=/d' .env.example > "$temporary"
  printf '\nDB_PASSWORD=%s\nLOCAL_DB_PORT=%s\nLOCAL_HTTP_PORT=%s\nAPP_SEED_DEMO_DATA=true\n' \
    "$db_password" "$db_port" "$http_port" >> "$temporary"
  ln -T -- "$temporary" .env || fail '.env already exists or could not be created. Existing configuration was preserved.'
  unlink "$temporary"
  trap - EXIT
fi

docker_timeout=300 compose up -d --no-recreate --wait --wait-timeout 90 postgres </dev/null >/dev/null 2>&1 ||
  fail 'PostgreSQL could not start or become healthy. Check Docker Desktop, the chosen DB port and docker compose ps.'
exec 8<&-
exec "$root/scripts/run-local.sh" --auto
