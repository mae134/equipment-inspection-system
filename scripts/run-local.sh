#!/usr/bin/env bash

set +ax
set -euo pipefail

usage() { printf 'Usage: scripts/run-local.sh [--init|--auto|--help]\n'; }

auto=false
case "$#:${1:-}" in
  0:) init=false ;;
  1:--init) init=true ;;
  1:--auto) init=false; auto=true ;;
  1:--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

root="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
# shellcheck source=scripts/lib/local.sh
source "$root/scripts/lib/local.sh"
for tool in docker pg_isready psql timeout flock java ss curl; do
  command -v "$tool" >/dev/null || fail "Install the required tool: $tool."
done
unset project docker_timeout
read_local_env
set_compose_project
lock_checkout
check_docker_context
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

confirm_initialization() {
  [[ -t 0 ]] || fail 'Run --init in an interactive terminal.'
  IFS= read -r -p 'Initialize this empty local database and start the application? [y/N] ' confirm ||
    fail 'Initialization cancelled.'
  [[ $confirm == y || $confirm == Y ]] || fail 'Initialization cancelled.'
}

schema=validate
if [[ $init == true ]]; then confirm_initialization; fi
if [[ $auto == true || $init == true ]]; then
  state=$(query "SELECT CASE
    WHEN to_regclass('public.users') IS NOT NULL THEN 'existing'
    WHEN EXISTS (
      SELECT FROM pg_class c JOIN pg_namespace n ON c.relnamespace = n.oid
      WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
      UNION ALL
      SELECT FROM pg_namespace WHERE left(nspname, 3) <> 'pg_'
        AND nspname NOT IN ('public', 'information_schema')
      UNION ALL
      SELECT FROM pg_proc p JOIN pg_namespace n ON p.pronamespace = n.oid
      WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
      UNION ALL SELECT FROM pg_extension WHERE extname <> 'plpgsql'
      UNION ALL SELECT FROM pg_event_trigger
      UNION ALL
      SELECT FROM pg_type t JOIN pg_namespace n ON t.typnamespace = n.oid
      WHERE left(n.nspname, 3) <> 'pg_' AND n.nspname <> 'information_schema'
    ) THEN 'ambiguous' ELSE 'empty' END") ||
    fail 'Could not check the local database schema.'
  if [[ $state == empty ]]; then
    init=true
  elif [[ $init == true ]]; then
    fail 'The database is already initialized or contains objects. Use normal startup; no reset was performed.'
  elif [[ $state != existing ]]; then
    fail 'Database contains objects without the expected application schema. Preserve it and check the recovery guide.'
  fi
else
  state=$(query "SELECT to_regclass('public.users') IS NOT NULL") ||
    fail 'Could not check the local database schema.'
  [[ $state == t ]] || fail 'The database is not initialized. Run scripts/run-local.sh --init.'
fi
if [[ $init == true ]]; then
  if [[ $auto == true ]]; then confirm_initialization; fi
  schema=update
fi

listeners=$(linux_listeners) || fail 'Could not inspect local listeners.'
if port_listens "$listeners" "$http_port"; then
  fail "HTTP port $http_port is already in use."
fi

java_bin=$(type -P java)
# Maven には DB の資格情報を渡さず、Java はクラスパス内の設定だけで起動する。
env -i PATH="$PATH" HOME="$HOME" LANG=C.UTF-8 ./mvnw -q -DskipTests package ||
  fail 'Build failed. Check Java 21 and Maven Wrapper output.'
jar="$root/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar"
[[ -f $jar && -r $jar ]] || fail 'The application JAR is missing after the build.'

printf 'Starting local application (dev profile)...\n'
# DB パスワードは引数に含めず、空の環境から専用の記述子で渡す。
# shellcheck disable=SC2016
(exec -c /bin/bash -c '
  set -euo pipefail
  IFS= read -r -d "" DB_PASSWORD <&3
  exec 3<&-
  export DB_PASSWORD DB_URL="$1" DB_USERNAME="$2" APP_SEED_DEMO_DATA="$3" LANG=C.UTF-8
  shift 3
  exec "$@"
' run-local "jdbc:postgresql://127.0.0.1:$db_port/$database" "$username" "$demo_data" "$java_bin" -Djava.net.preferIPv4Stack=true -jar "$jar" \
  --spring.config.location=classpath:/ --spring.profiles.active=dev --server.address=127.0.0.1 \
  "--server.port=$http_port" "--spring.jpa.hibernate.ddl-auto=$schema" "--app.init.require-empty=$init" \
  --spring.jpa.show-sql=false 3< <(printf '%s\0' "$db_password") ) &
java_pid=$!

stop_java() {
  local deadline=$((SECONDS + 10))
  kill -TERM "$java_pid" 2>/dev/null || :
  while kill -0 "$java_pid" 2>/dev/null && (( SECONDS < deadline )); do sleep 0.2; done
  kill -KILL "$java_pid" 2>/dev/null || :
  wait "$java_pid" 2>/dev/null || :
}

# 非同期の Bash 子プロセスは SIGINT を無視するため、JVM には TERM を送る。
# shellcheck disable=SC2317
forward_signal() {
  stop_java
  exit "$1"
}
trap 'forward_signal 130' INT
trap 'forward_signal 143' TERM
trap 'forward_signal 129' HUP

# 同じ PID が IPv4 ループバックで待ち受けている場合だけ HTTP 応答を採用する。
owns_http_listener() {
  local listeners
  listeners=$(timeout 2s ss -H -ltnp "sport = :$http_port") || return 1
  awk -v endpoint="127.0.0.1:$http_port" -v owner="pid=$java_pid,"     '$4 == endpoint && index($0, owner) { found=1 } END { exit !found }' <<< "$listeners"
}

deadline=$((SECONDS + 120))
while kill -0 "$java_pid" 2>/dev/null && (( SECONDS < deadline )); do
  if owns_http_listener &&
      http_status=$(curl -q --noproxy '*' --silent --max-time 2 --output /dev/null \
        --write-out '%{http_code}' "http://127.0.0.1:$http_port/login") &&
      [[ $http_status == 200 ]] &&
      owns_http_listener && kill -0 "$java_pid" 2>/dev/null; then
    printf 'Application ready: http://localhost:%s/login\n' "$http_port"
    printf 'Initial local demo accounts (existing accounts may differ): admin@example.com / inspector@example.com, password: password\n'
    wait "$java_pid"
    exit $?
  fi
  sleep 1
done
if kill -0 "$java_pid" 2>/dev/null; then
  stop_java
  fail 'Application readiness timed out. Check the startup output and HTTP port.'
fi
status=0
wait "$java_pid" || status=$?
printf 'Application exited before readiness. Check the startup output.\n' >&2
(( status != 0 )) || status=1
exit "$status"
