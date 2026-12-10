#!/usr/bin/env bash
# shellcheck disable=SC2154

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

consent() {
  local answer
  [[ -t 0 ]] || fail 'Run this command in an interactive terminal.'
  IFS= read -r -p "$1 [y/N] " answer || fail 'Cancelled.'
  [[ $answer == y || $answer == Y ]] || fail 'Cancelled.'
}

lock_checkout() {
  # 引き継いだ同じディレクトリの FD に対して flock を再実行できる。
  if [[ ! /proc/self/fd/9 -ef $root ]]; then
    exec 9<"$root"
  fi
  flock -n 9 || fail 'Another local launcher is running for this checkout.'
}

read_local_env() {
  [[ -f .env && -r .env && ! -L .env ]] ||
    fail 'Create a trusted local .env from .env.example in the repository root.'
  local key value line literal port
  local -A seen=()
  unset db_password
  db_port=5433 http_port=8080 demo_data=true
  literal="^'([^'\\\\]*)'$"
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    case "$line" in
      ''|'#'*) continue ;;
      DB_PASSWORD=*|LOCAL_DB_PORT=*|LOCAL_HTTP_PORT=*|APP_SEED_DEMO_DATA=*)
        key=${line%%=*}
        value=${line#*=}
        [[ ! -v seen[$key] ]] || fail 'Remove duplicate local settings in .env.'
        seen[$key]=1
        case "$key" in
          DB_PASSWORD)
            if [[ $value =~ $literal ]]; then
              db_password=${BASH_REMATCH[1]}
            elif [[ $value =~ ^[a-zA-Z0-9_@%+=:.,/~!-]+$ ]]; then
              db_password=$value
            else
              fail 'Set DB_PASSWORD to a nonempty literal as described in .env.example.'
            fi ;;
          LOCAL_DB_PORT) db_port=$value ;;
          LOCAL_HTTP_PORT) http_port=$value ;;
          APP_SEED_DEMO_DATA) demo_data=$value ;;
        esac ;;
      # AWS 用などの設定を Java や接続確認に取り込まない。
      COMPOSE_*=*|DOCKER_*=*) fail 'Remove Docker or Compose overrides from the local .env.' ;;
      [A-Za-z_]*=*) [[ ${line%%=*} =~ ^[A-Za-z_][A-Za-z_0-9]*$ ]] ||
        fail 'Use one KEY=value entry per line in .env.' ;;
      *) [[ $line =~ ^[[:space:]]*$ ]] || fail 'Use one KEY=value entry per line in .env.' ;;
    esac
  done < .env
  [[ -n ${db_password:-} && $db_password != change-me ]] ||
    fail 'Set DB_PASSWORD for the local PostgreSQL volume in .env.'
  [[ $demo_data == true || $demo_data == false ]] || fail 'Set APP_SEED_DEMO_DATA to true or false.'
  for port in "$db_port" "$http_port"; do
    if [[ ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
      fail 'Set local ports to decimal numbers from 1 to 65535 without leading zeroes.'
    fi
  done
  [[ $db_port != "$http_port" ]] || fail 'Set different DB and HTTP ports.'
}

docker_local() {
  local var
  for var in "${!COMPOSE_@}"; do unset "$var"; done
  unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG
  timeout "${docker_timeout:-10}s" docker --context default "$@"
}
compose() {
  DB_PASSWORD=$db_password LOCAL_DB_PORT=$db_port docker_local compose \
    --project-name "$project" --project-directory "$root" -f "$root/compose.yaml" --env-file "$root/.env" "$@"
}
set_compose_project() {
  project=$(LC_ALL=C basename "$root" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C tr -cd 'a-z0-9_-' | sed 's/^[^a-z0-9]*//')
  [[ -n $project ]] || fail 'Use a checkout directory with an alphanumeric Compose project name.'
}

check_docker_context() {
  local endpoint
  endpoint=$(docker_local context inspect default --format '{{.Endpoints.docker.Host}}' 2>/dev/null) ||
    fail 'Start the local Docker Engine or Docker Desktop with WSL integration enabled.'
  [[ $endpoint == unix:///var/run/docker.sock ]] ||
    fail 'Use the default local Docker context on /var/run/docker.sock.'
}

linux_listeners() {
  timeout 5s ss -H -ltn | awk '{ sub(/^.*:/, "", $4); print $4 }'
}

port_listens() {
  [[ $'\n'$1$'\n' == *$'\n'"$2"$'\n'* ]]
}
