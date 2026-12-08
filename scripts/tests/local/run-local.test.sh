#!/usr/bin/env bash

set -euo pipefail
repo="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/project/scripts" "$work/project/target" "$work/bin"
project="$work/project"
cp "$repo/scripts/run-local.sh" "$project/scripts/"
touch "$project/compose.yaml" "$project/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar"
export PATH="$work/bin:$PATH" MOCK_ROOT="$work"
launcher="$project/scripts/run-local.sh"

cat > "$work/bin/docker" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $1 == --context && $2 == default ]]
[[ ! -v DOCKER_HOST && ! -v COMPOSE_PROJECT_NAME ]]
case " $* " in
  *' context inspect '*) printf '%s\n' "${MOCK_ENDPOINT:-unix:///var/run/docker.sock}" ;;
  *' ps --status running '*) [[ ${MOCK_DB:-} == stopped ]] || printf '%064d\n' 1 ;;
  *' port postgres '*) printf '%s\n' "${MOCK_MAPPING:-127.0.0.1:5433}" ;;
  *' exec -T postgres '*) [[ ! -t 0 ]]; printf '123\n' ;;
  *) exit 98 ;;
esac
STUB
cat > "$work/bin/pg_isready" <<'STUB'
#!/bin/bash
[[ ${MOCK_DB:-} != unready ]]
STUB
cat > "$work/bin/sleep" <<'STUB'
#!/bin/bash
exit 0
STUB
cat > "$work/bin/psql" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $PGPASSWORD == 'synthetic-test' && $PGREQUIREAUTH == scram-sha-256 && ! -v PGSERVICE ]]
[[ " $* " == *'-h 127.0.0.1 -p 5433 -U equipment_user -d equipment_inspection'* ]]
[[ " $* " != *synthetic-test* ]]
if [[ ${MOCK_DB:-} == bad-auth ]]; then
  printf 'synthetic-test\n' >&2
  exit 2
fi
case " $* " in
  *pg_control_system*) printf '%s\n' "${MOCK_IDENTITY:-123}" ;;
  *"to_regnamespace('equipment_inspection_init_pending')"*) printf '%s\n' "${MOCK_PENDING:-f}" ;;
  *pg_class*) [[ $* == *"left(n.nspname, 3) <> 'pg_'"* ]]; printf '%s\n' "${MOCK_INIT_STATE:-t}" ;;
  *to_regclass*) printf '%s\n' "${MOCK_NORMAL_STATE:-t}" ;;
  *) exit 99 ;;
esac
STUB
cat > "$work/project/mvnw" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ ! -v DB_PASSWORD && ! -v JAVA_TOOL_OPTIONS ]]
[[ $* == '-q -DskipTests package' ]]
STUB
cat > "$work/bin/java" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $1 == -Djava.net.preferIPv4Stack=true && $2 == -jar ]]
[[ $DB_PASSWORD == synthetic-test && $DB_USERNAME == equipment_user ]]
[[ $APP_SEED_DEMO_DATA == true || $APP_SEED_DEMO_DATA == false ]]
printf "Seed policy: %s\n" "$APP_SEED_DEMO_DATA"
[[ $DB_URL == jdbc:postgresql://127.0.0.1:5433/equipment_inspection ]]
[[ ! -v JAVA_TOOL_OPTIONS && ! -v SPRING_DATASOURCE_URL && ! -v SPRING_PROFILES_ACTIVE ]]
[[ " $* " == *' --spring.profiles.active=dev --server.address=127.0.0.1 '* && " $* " != *synthetic-test* ]]
case " $* " in
  *' --spring.jpa.hibernate.ddl-auto=validate --app.init.require-empty=false '*) printf 'Java normal\n'; exit 7 ;;
  *' --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true '*) printf 'Java init\n' ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$work/bin/"* "$work/project/mvnw"
cd "$work"

assert_run() {
  local expected=$1 message=$2 status=0
  shift 2
  output=$("$@" 2>&1) || status=$?
  if [[ $status != "$expected" || $output != *"$message"* || $output == *synthetic-test* ]]; then
    printf 'FAIL: expected %s and message %s, got %s\n' "$expected" "$message" "$status" >&2
    exit 1
  fi
  if [[ $expected == 1 || $expected == 2 ]]; then [[ $output != *'Java normal'* && $output != *'Java init'* ]]; fi
}

assert_run 0 'Usage:' "$launcher" --help
assert_run 2 'Usage:' "$launcher" --unknown
assert_run 1 'Create a trusted local' "$launcher"
printf 'ALERT_EMAIL=\n' > "$project/.env"
assert_run 1 'Set DB_PASSWORD' "$launcher"
printf 'DB_PASSWORD=synthetic-test\nLOCAL_DB_PORT=05433\n' > "$project/.env"
assert_run 1 'decimal numbers' "$launcher"
printf "%s\n" "DB_PASSWORD='synthetic-test'" 'ALERT_EMAIL=' > "$project/.env"
assert_run 1 'default local Docker' env MOCK_ENDPOINT=ssh://example.invalid "$launcher"
assert_run 1 'PostgreSQL service for this checkout' env MOCK_DB=stopped "$launcher"
assert_run 1 'loopback binding' env MOCK_MAPPING=0.0.0.0:5433 "$launcher"
assert_run 1 'not accepting connections' env MOCK_DB=unready "$launcher"
assert_run 1 'authentication or local DB verification failed' env MOCK_DB=bad-auth "$launcher"
assert_run 1 'not connected to the Compose' env MOCK_IDENTITY=456 "$launcher"
assert_run 1 'initialization was interrupted' env MOCK_PENDING=t "$launcher"
assert_run 1 'not initialized' env MOCK_NORMAL_STATE=f "$launcher"
assert_run 1 'interactive terminal' "$launcher" --init </dev/null
printf -v cmd '%q --init' "$launcher"
run_interactive() {
  printf '%s\n' "$1" | script -qec "$cmd" /dev/null
}

assert_run 1 'already initialized' run_interactive y
MOCK_PENDING=t assert_run 1 'initialization was interrupted' run_interactive y
assert_run 1 'Initialization cancelled' run_interactive n
MOCK_INIT_STATE=f assert_run 0 'Java init' run_interactive y
assert_run 7 'Java normal' env JAVA_TOOL_OPTIONS=-Dunsafe SPRING_DATASOURCE_URL=remote \
  SPRING_PROFILES_ACTIVE=prod PGSERVICE=unsafe DOCKER_HOST=ssh://example.invalid \
  COMPOSE_PROJECT_NAME=wrong DB_PASSWORD=wrong bash -x "$launcher"

printf 'DB_PASSWORD=synthetic-test\nAPP_SEED_DEMO_DATA=invalid\n' > "$project/.env"
assert_run 1 'Set APP_SEED_DEMO_DATA to true or false' "$launcher"
printf 'DB_PASSWORD=synthetic-test\nAPP_SEED_DEMO_DATA=false\n' > "$project/.env"
assert_run 7 'Seed policy: false' "$launcher"
assert_run 7 'Seed policy: false' env APP_SEED_DEMO_DATA=true "$launcher"

printf 'DB_PASSWORD=change-me\n' > "$project/.env"
assert_run 1 'Set DB_PASSWORD' "$launcher"

printf 'PASS: 23 local launcher cases\n'
