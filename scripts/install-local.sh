#!/usr/bin/env bash

set +ax
set -euo pipefail

root="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=scripts/lib/local.sh
source "$root/scripts/lib/local.sh"
unset docker_timeout
[[ $# == 0 && $EUID != 0 && -t 0 ]] || fail 'Run scripts/install-local.sh as a normal user in Ubuntu.'
if ! grep -qx 'ID=ubuntu' /etc/os-release || ! grep -Eq '^VERSION_ID="?24\.04"?$' /etc/os-release; then
  fail 'This workflow requires Ubuntu 24.04 LTS.'
fi
uname -r | grep -qi 'microsoft.*wsl2' || fail 'Run this workflow in WSL 2.'
command -v netstat.exe >/dev/null || fail 'Enable Windows executable interoperability in Ubuntu.'
command -v docker >/dev/null || fail 'Start Docker Desktop and enable WSL integration for Ubuntu.'
check_docker_context
if ! docker_local compose version >/dev/null 2>&1 ||
    ! docker_local info --format '{{.ServerVersion}}' >/dev/null 2>&1; then
  fail 'Docker Engine and bundled Compose must be available from this Ubuntu user.'
fi

java_ok() {
  local version compiler
  version=$(env -u JAVA_TOOL_OPTIONS -u JDK_JAVA_OPTIONS -u _JAVA_OPTIONS java -version 2>&1) &&
    compiler=$(env -u JAVA_TOOL_OPTIONS -u JDK_JAVA_OPTIONS -u _JAVA_OPTIONS javac -version 2>&1) &&
    [[ $version =~ version\ \"21([.\"]|$) && $compiler =~ ^javac\ 21([.]|$) ]]
}
pg_client_ok() {
  local version
  version=$("$1" --version 2>/dev/null) || return 1
  [[ $version =~ \(PostgreSQL\)\ ([0-9]+)\. ]] && (( BASH_REMATCH[1] >= 16 ))
}
missing_packages() {
  packages=()
  command -v git >/dev/null || packages+=(git)
  java_ok || packages+=(openjdk-21-jdk)
  if ! pg_client_ok psql || ! pg_client_ok pg_isready; then packages+=(postgresql-client-16); fi
  command -v bash >/dev/null || packages+=(bash)
  command -v timeout od tr mktemp ln unlink >/dev/null || packages+=(coreutils)
  command -v flock >/dev/null || packages+=(util-linux)
  command -v ss >/dev/null || packages+=(iproute2)
  command -v awk >/dev/null || packages+=(mawk)
  command -v sed >/dev/null || packages+=(sed)
  command -v curl >/dev/null || packages+=(curl)
  command -v unzip >/dev/null || packages+=(unzip)
  [[ -s /etc/ssl/certs/ca-certificates.crt ]] || packages+=(ca-certificates)
}

missing_packages
if (( ${#packages[@]} )); then
  printf 'Missing packages for checkout, Java build, PostgreSQL connectivity or local setup: %s\n' "${packages[*]}"
  printf 'APT may need extra dependencies. sudo is used only for installing packages or refreshing package metadata.\n'
  if [[ " ${packages[*]} " == *' openjdk-21-jdk '* ]]; then
    printf 'Installing the JDK may update Java links managed automatically by Ubuntu alternatives. The script does not select global alternatives.\n'
  fi
  if ! plan=$(LC_ALL=C apt-get -s --no-remove --no-install-recommends install "${packages[@]}" 2>/dev/null); then
    consent 'Refresh Ubuntu package metadata with sudo apt-get update and check again?'
    sudo apt-get update || fail 'APT refresh failed. Check Ubuntu package sources.'
    plan=$(LC_ALL=C apt-get -s --no-remove --no-install-recommends install "${packages[@]}") ||
      fail 'APT cannot install the required packages. Review the package sources and existing versions.'
  fi
  printf '%s\n' "$plan"
  consent 'Install these Ubuntu packages and the listed dependency changes with sudo?'
  sudo apt-get --no-remove --no-install-recommends install "${packages[@]}" ||
    fail 'Package installation failed or was cancelled. Review the APT output before retrying.'
fi
missing_packages
(( ${#packages[@]} == 0 )) ||
  fail "Requirements still missing (${packages[*]}). Check PATH and select Java 21 for this terminal without changing global alternatives."
exec "$root/scripts/setup-local.sh"
