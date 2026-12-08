#!/usr/bin/env bash

set +ax
set -euo pipefail

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() { printf 'Usage: scripts/run-local.sh [--init|--help]\n'; }

case "$#:${1:-}" in
  0:) init=false ;;
  1:--init) init=true ;;
  1:--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

root="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
[[ -f .env && -r .env && ! -L .env ]] ||
  fail 'Create a trusted local .env from .env.example in the repository root.'
for tool in docker pg_isready psql timeout flock java; do
  command -v "$tool" >/dev/null || fail "Install the required tool: $tool."
done

unset db_password key value line
db_port=5433 http_port=8080 demo_data=true
declare -A seen=()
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
    [A-Za-z_]*=*) continue ;;
    *) [[ $line =~ ^[[:space:]]*$ ]] || fail 'Use one KEY=value entry per line in .env.' ;;
  esac
done < .env
unset line value
[[ -n ${db_password:-} && $db_password != change-me ]] ||
  fail 'Set DB_PASSWORD for the local PostgreSQL volume in .env.'
[[ $demo_data == true || $demo_data == false ]] || fail 'Set APP_SEED_DEMO_DATA to true or false.'
for port in "$db_port" "$http_port"; do
  if [[ ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
    fail 'Set local ports to decimal numbers from 1 to 65535 without leading zeroes.'
  fi
done

# 同じチェックアウトから起動と初期化を重ねて実行しない。
exec 9<"$root"
flock -n 9 || fail 'Another local launcher is running for this checkout.'

docker_local() {
  local var
  for var in "${!COMPOSE_@}"; do unset "$var"; done
  unset DOCKER_HOST DOCKER_CONTEXT
  timeout 10s docker --context default "$@"
}
compose() {
  DB_PASSWORD=$db_password LOCAL_DB_PORT=$db_port docker_local compose \
    --project-directory "$root" -f "$root/compose.yaml" --env-file "$root/.env" "$@"
}
endpoint=$(docker_local context inspect default --format '{{.Endpoints.docker.Host}}' 2>/dev/null) ||
  fail 'Start the local Docker Engine or Docker Desktop with WSL integration enabled.'
[[ $endpoint == unix:///var/run/docker.sock ]] ||
  fail 'Use the default local Docker context on /var/run/docker.sock.'
container=$(compose ps --status running -q postgres 2>/dev/null) ||
  fail 'Check the local Docker Engine and Compose settings.'
[[ $container =~ ^[a-f0-9]{12,64}$ ]] ||
  fail 'Start the PostgreSQL service for this checkout with docker compose up -d postgres.'
published=$(compose port postgres 5432 2>/dev/null) ||
  fail 'Check the local PostgreSQL port with docker compose ps.'
[[ $published == "127.0.0.1:$db_port" ]] ||
  fail 'The Compose PostgreSQL port does not match the expected loopback binding.'

readonly database=equipment_inspection username=equipment_user
readonly identity_query='SELECT system_identifier FROM pg_control_system()'
ready=false
for ((attempt=0; attempt<5; attempt++)); do
  if timeout 3s pg_isready -h 127.0.0.1 -p "$db_port" -U "$username" -d "$database" -t 2 >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 1
done
[[ $ready == true ]] || fail 'PostgreSQL is not accepting connections. Check docker compose ps.'

query() (
  local var
  for var in "${!PG@}"; do unset "$var"; done
  PGPASSWORD=$db_password PGREQUIREAUTH=scram-sha-256 PGCONNECT_TIMEOUT=3 \
    timeout 5s psql -X -w -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$db_port" \
    -U "$username" -d "$database" -c "$1" 2>/dev/null
)
actual=$(query "$identity_query") ||
  fail 'PostgreSQL authentication or local DB verification failed. Check psql 16+, .env and the existing volume password.'
expected=$(compose exec -T postgres psql -X -w -At -v ON_ERROR_STOP=1 \
  -U "$username" -d "$database" -c "$identity_query" </dev/null 2>/dev/null) ||
  fail 'Could not verify the running Compose PostgreSQL instance.'
[[ $actual =~ ^[0-9]+$ && $actual == "$expected" ]] ||
  fail 'The port is not connected to the Compose PostgreSQL instance for this checkout.'

printf 'Local PostgreSQL target: 127.0.0.1:%s/%s\n' "$db_port" "$database"
pending=$(query "SELECT to_regnamespace('equipment_inspection_init_pending') IS NOT NULL") ||
  fail 'Could not check for interrupted local database initialization.'
[[ $pending == f ]] ||
  fail 'Local database initialization was interrupted. Preserve this database and see docs/development/docker-compose.md for recovery.'

schema=validate
if [[ $init == true ]]; then
  [[ -t 0 ]] || fail 'Run --init in an interactive terminal.'
  IFS= read -r -p 'Initialize this empty local database and start the application? [y/N] ' confirm ||
    fail 'Initialization cancelled.'
  [[ $confirm == y || $confirm == Y ]] || fail 'Initialization cancelled.'
  state=$(query "SELECT EXISTS (SELECT FROM pg_class c JOIN pg_namespace n ON c.relnamespace = n.oid WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema')") ||
    fail 'Could not check the local database schema.'
  [[ $state == f ]] || fail 'The database is already initialized or contains objects. Use normal startup; no reset was performed.'
  schema=update
else
  state=$(query "SELECT to_regclass('public.users') IS NOT NULL") ||
    fail 'Could not check the local database schema.'
  [[ $state == t ]] || fail 'The database is not initialized. Run scripts/run-local.sh --init.'
fi

java_bin=$(type -P java)
# Maven には DB の資格情報を渡さず、Java はクラスパス内の設定だけで起動する。
env -i PATH="$PATH" HOME="$HOME" LANG=C.UTF-8 ./mvnw -q -DskipTests package ||
  fail 'Build failed. Check Java 21 and Maven Wrapper output.'
jar="$root/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar"
[[ -f $jar && -r $jar ]] || fail 'The application JAR is missing after the build.'

printf 'Starting local application on http://localhost:%s (dev profile).\n' "$http_port"
# DB パスワードは引数に含めず、空の環境から専用の記述子で渡す。
# shellcheck disable=SC2016
exec -c /bin/bash -c '
  set -euo pipefail
  IFS= read -r -d "" DB_PASSWORD <&3
  exec 3<&-
  export DB_PASSWORD DB_URL="$1" DB_USERNAME="$2" APP_SEED_DEMO_DATA="$3" LANG=C.UTF-8
  shift 3
  exec "$@"
' run-local "jdbc:postgresql://127.0.0.1:$db_port/$database" "$username" "$demo_data" "$java_bin" -Djava.net.preferIPv4Stack=true -jar "$jar" \
  --spring.config.location=classpath:/ --spring.profiles.active=dev --server.address=127.0.0.1 \
  "--server.port=$http_port" "--spring.jpa.hibernate.ddl-auto=$schema" "--app.init.require-empty=$init" \
  --spring.jpa.show-sql=false 3< <(printf '%s\0' "$db_password")
