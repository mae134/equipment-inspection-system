#!/usr/bin/env bash

set -euo pipefail
repo="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
project="$work/project"
mkdir -p "$project/scripts/lib" "$work/bin"
cp "$repo/scripts/setup-local.sh" "$project/scripts/"
cp "$repo/scripts/lib/local.sh" "$project/scripts/lib/"
cp "$repo/.env.example" "$repo/compose.yaml" "$project/"
export PATH="$work/bin:$PATH" MOCK_WORK="$work"

cat > "$work/bin/docker" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $1 == --context && $2 == default && ! -v DOCKER_HOST && ! -v COMPOSE_PROJECT_NAME ]]
case " $* " in
  *' context inspect '*) printf '%s\n' "${MOCK_CONTEXT:-unix:///var/run/docker.sock}" ;;
  *' info '*) [[ ${MOCK_ENGINE:-up} == up ]] ;;
  *' ps -aq '*) if [[ ${MOCK_OWNER:-none} != none ]]; then printf '123456789abc\n'; fi ;;
  *' volume ls '*) if [[ ${MOCK_VOLUME:-none} != none ]]; then printf 'project_postgres-data\n'; fi ;;
  *' volume inspect '*) printf 'project|postgres-data\n' ;;
  *' project.working_dir'*|*'com.docker.compose.project.working_dir'*)
    parent="$MOCK_WORK/project"
    if [[ ${MOCK_OWNER:-} == foreign ]]; then parent=/another/project; fi
    printf '%s|%s/compose.yaml|postgres\n' "$parent" "$parent"
    ;;
  *'.Mounts'*) printf 'volume|project_postgres-data\n' ;;
  *'.HostConfig.PortBindings'*) printf '127.0.0.1:5434\n' ;;
  *'.State.Running'*) printf 'true\n' ;;
  *' compose '*)
    [[ " $* " == *' --project-name project '* && " $* " == *' up -d --no-recreate --wait --wait-timeout 90 postgres ' ]]
    [[ $DB_PASSWORD =~ ^[a-f0-9]{48}$ && $LOCAL_DB_PORT == 5434 ]]
    touch "$MOCK_WORK/compose-started"
    [[ ${MOCK_FAIL_START:-no} == no ]]
    ;;
  *) exit 97 ;;
esac
STUB
cat > "$work/bin/ss" <<'STUB'
#!/bin/bash
printf 'LISTEN 0 32 127.0.0.1:5433 0.0.0.0:*\n'
STUB
cat > "$work/bin/netstat.exe" <<'STUB'
#!/bin/bash
[[ ${MOCK_WINDOWS:-yes} == yes ]] || exit 2
printf '  TCP    [::]:8080    [::]:0    LISTENING    1234\r\n'
STUB
cat > "$project/scripts/run-local.sh" <<'STUB'
#!/bin/bash
set -euo pipefail
[[ $* == --auto && -t 0 && /proc/self/fd/9 -ef $PWD ]]
flock -n 9
printf 'launcher called\n'
STUB
chmod +x "$work/bin/"* "$project/scripts/run-local.sh"
printf -v cmd '%q' "$project/scripts/setup-local.sh"
run_case() {
  local expected=$1 answer=$2 needle=$3 actual=0
  shift 3
  output=$(printf '%s\n' "$answer" | env DOCKER_HOST=ssh://wrong COMPOSE_PROJECT_NAME=wrong "$@" script -qec "$cmd" /dev/null 2>&1) || actual=$?
  if [[ $actual != "$expected" || $output != *"$needle"* ]]; then
    printf 'Expected status %s and %s, got %s\n%s\n' "$expected" "$needle" "$actual" "$output" >&2
    exit 1
  fi
}
run_case 1 n 'Cancelled'
[[ ! -e $project/.env && ! -e $work/compose-started ]]
run_case 1 n 'default local Docker' MOCK_CONTEXT=ssh://example.invalid
run_case 1 n 'enable WSL integration' MOCK_ENGINE=down
run_case 1 n 'Existing volume without .env' MOCK_VOLUME=present
run_case 1 n 'cannot be attributed' MOCK_VOLUME=present MOCK_OWNER=foreign
run_case 1 n 'Windows TCP listeners' MOCK_WINDOWS=no
run_case 0 y 'launcher called'
[[ $(stat -c %a "$project/.env") == 600 ]]
grep -qx 'LOCAL_DB_PORT=5434' "$project/.env"
grep -qx 'LOCAL_HTTP_PORT=8081' "$project/.env"
grep -qx 'APP_SEED_DEMO_DATA=true' "$project/.env"
password=$(sed -n 's/^DB_PASSWORD=//p' "$project/.env")
[[ $password =~ ^[a-f0-9]{48}$ && $output != *"$password"* ]]
cp "$project/.env" "$work/original"
run_case 0 y 'launcher called' MOCK_VOLUME=present MOCK_OWNER=own
cmp "$work/original" "$project/.env"
run_case 1 y 'could not start' MOCK_VOLUME=present MOCK_OWNER=own MOCK_FAIL_START=yes
cmp "$work/original" "$project/.env"
run_case 1 y 'no container proving ownership' MOCK_VOLUME=present
cp "$project/.env" "$work/valid"
printf '\nCOMPOSE_REMOVE_ORPHANS=true\n' >> "$project/.env"
run_case 1 y 'Remove Docker or Compose overrides'
cmp -s "$work/valid" "$project/.env" && exit 1

cp "$repo/scripts/install-local.sh" "$project/scripts/"
cat > "$project/scripts/setup-local.sh" <<'STUB'
#!/bin/bash
printf 'setup called\n'
STUB
cat > "$work/bin/grep" <<'STUB'
#!/bin/bash
if [[ ${*: -1} == /etc/os-release ]]; then exit 0; fi
exec /usr/bin/grep "$@"
STUB
cat > "$work/bin/uname" <<'STUB'
#!/bin/bash
printf 'microsoft-standard-WSL2\n'
STUB
cat > "$work/bin/java" <<'STUB'
#!/bin/bash
if [[ ${MOCK_JAVA:-yes} == yes || -f $MOCK_WORK/dependencies-installed ]]; then
  printf 'openjdk version "21.0.1"\n' >&2
else
  printf 'openjdk version "17.0.1"\n' >&2
fi
STUB
cat > "$work/bin/javac" <<'STUB'
#!/bin/bash
printf 'javac 21.0.1\n'
STUB
cat > "$work/bin/psql" <<'STUB'
#!/bin/bash
printf 'psql (PostgreSQL) 16.1\n'
STUB
cp "$work/bin/psql" "$work/bin/pg_isready"
cat > "$work/bin/apt-get" <<'STUB'
#!/bin/bash
[[ $* == '-s --no-remove --no-install-recommends install openjdk-21-jdk' ]]
printf 'APT simulation: install JDK 21\n'
STUB
cat > "$work/bin/sudo" <<'STUB'
#!/bin/bash
[[ $* == 'apt-get --no-remove --no-install-recommends install openjdk-21-jdk' ]]
[[ ${MOCK_APT_FAIL:-no} == no ]] || exit 3
touch "$MOCK_WORK/dependencies-installed"
STUB
sed -i "/\*' info '\*)/a\  *' compose version '*) printf 'v5.0.2\\n' ;;" "$work/bin/docker"
chmod +x "$work/bin/"*
printf -v cmd '%q' "$project/scripts/install-local.sh"
run_case 0 n 'setup called'
run_case 1 n 'Cancelled' MOCK_JAVA=no
[[ ! -e $work/dependencies-installed ]]
run_case 1 y 'Package installation failed' MOCK_JAVA=no MOCK_APT_FAIL=yes
[[ ! -e $work/dependencies-installed ]]
run_case 0 y 'setup called' MOCK_JAVA=no
[[ -e $work/dependencies-installed ]]

printf 'PASS: 11 setup and 4 dependency cases\n'

# PowerShell から WSL に渡す Bash 本文をそのまま検証する。
windows_script="$repo/scripts/install-windows.ps1"
extract_wsl_body() {
  awk -v name="$1" '$1 == "$" name && $2 == "=" { body=1; next } body && /^\047@/ { exit } body' "$windows_script"
}
extract_wsl_body bootstrap | sed 's/COMMIT_PLACEHOLDER/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/' > "$work/bootstrap.sh"
extract_wsl_body dockerProbe > "$work/docker-probe.sh"
[[ -s $work/bootstrap.sh && -s $work/docker-probe.sh ]]

cat > "$work/bin/git" <<'STUB'
#!/bin/bash
set -euo pipefail
repository=https://github.com/mae134/equipment-inspection-system.git
files=(install-windows.ps1 install-local.sh setup-local.sh run-local.sh lib/local.sh)
case "$*" in
  *' clone '*)
    dest=${*: -1}
    mkdir "$dest/.git"
    [[ ${MOCK_BOOTSTRAP_FAILURE:-} != clone ]] || exit 41
    ;;
  *' checkout '*)
    dest=$2
    mkdir -p "$dest/scripts/lib"
    for file in "${files[@]}"; do printf '#!/bin/bash\nprintf "reviewed setup called\\n"\n' > "$dest/scripts/$file"; done
    chmod +x "$dest/scripts/install-local.sh"
    [[ ${MOCK_BOOTSTRAP_FAILURE:-} != checkout ]] || exit 42
    if [[ ${MOCK_BOOTSTRAP_FAILURE:-} == collision ]]; then
      mkdir "$HOME/equipment-inspection-system"
      touch "$HOME/equipment-inspection-system/keep"
    fi
    ;;
  *' remote get-url origin') printf '%s\n' "$repository" ;;
  *' rev-parse HEAD') printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' ;;
  *' status --porcelain '*) ;;
  *' show '*) cat "$2/${4#*:}" ;;
  *) exit 90 ;;
esac
STUB
chmod +x "$work/bin/git"
mkdir "$work/windows-home"
export HOME="$work/windows-home"
checkout="$HOME/equipment-inspection-system"
printf -v cmd 'bash %q' "$work/bootstrap.sh"
run_case 41 y 'Clone the reviewed revision' MOCK_BOOTSTRAP_FAILURE=clone
[[ ! -e $checkout ]]
run_case 42 y 'Clone the reviewed revision' MOCK_BOOTSTRAP_FAILURE=checkout
[[ ! -e $checkout ]]
run_case 0 y 'reviewed setup called' MOCK_BOOTSTRAP_FAILURE=
run_case 0 n 'reviewed setup called' MOCK_BOOTSTRAP_FAILURE=
mkdir "$work/collision-home"
HOME="$work/collision-home" run_case 1 y 'Any existing destination was preserved' MOCK_BOOTSTRAP_FAILURE=collision
[[ -f $work/collision-home/equipment-inspection-system/keep ]]
HOME="$work/collision-home" run_case 1 y 'was not updated'
[[ -f $work/collision-home/equipment-inspection-system/keep ]]

(
  # shellcheck disable=SC2317
  test() { [[ $* == '-S /var/run/docker.sock' && ${MOCK_LOCAL_SOCKET:-} == yes ]]; }
  # shellcheck disable=SC2317
  docker() {
    [[ ! -v DOCKER_HOST && ! -v DOCKER_CONTEXT && ! -v DOCKER_CONFIG ]] || return 1
    [[ $1 == --host && $2 == unix:///var/run/docker.sock ]] || return 1
    printf '%s\n' "${*:3}" >> "$MOCK_WORK/probe-calls"
  }
  # shellcheck disable=SC2317
  timeout() { [[ $1 == 5s ]] || return 1; shift; "$@"; }
  export -f test docker timeout
  export DOCKER_HOST=tcp://remote.invalid:2375 DOCKER_CONTEXT=remote DOCKER_CONFIG=/elsewhere
  if bash "$work/docker-probe.sh"; then exit 1; fi
  [[ ! -e $work/probe-calls ]]
  MOCK_LOCAL_SOCKET=yes bash "$work/docker-probe.sh"
  [[ $(<"$work/probe-calls") == $'info\ncompose version' ]]
  [[ $DOCKER_HOST == tcp://remote.invalid:2375 ]]
)

printf 'PASS: Windows checkout retry, destination preservation and local Docker probe\n'
