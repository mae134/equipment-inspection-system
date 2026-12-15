#!/usr/bin/env bash
set -euo pipefail

repo=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
work=$(cd -- "$work" && pwd -P)
mkdir -p "$work/bin" "$work/checkout/scripts/launcher"
cp -R -- "$repo/linux" "$work/checkout/"
cp -- "$repo/scripts/launcher/full-compose.sh" "$work/checkout/scripts/launcher/"

owner=$(printf 'linux:%s' "$work/checkout" | sha256sum)
owner=${owner%% *}
config="$work/checkout/.env.launcher.$owner"
printf 'LOCAL_LAUNCHER_OWNER=%s\nLOCAL_LAUNCHER_PROJECT=inspection-%032d\nFULL_APP_PORT=8081\nFULL_DB_PASSWORD=%064d\nLOCAL_LAUNCHER_STATE=ready\n' \
  "$owner" 0 0 > "$config"

cat > "$work/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -eu
for name in DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH BUILDKIT_HOST BUILDX_CONFIG; do
  [[ ! -v $name ]] || exit 91
done
[[ ${BUILDX_BUILDER:-} == default ]] || exit 92
case "$*" in
  "--context default context inspect default --format {{.Endpoints.docker.Host}}")
    printf 'inspect\n' >> "$DOCKER_TEST_LOG"
    printf '%s\n' "$DOCKER_TEST_ENDPOINT"
    ;;
  "--host unix:///var/run/docker.sock info --format {{.OSType}} {{.ServerVersion}}")
    printf 'local-info\n' >> "$DOCKER_TEST_LOG"
    # Stop at the daemon boundary. This fixture never performs resource operations.
    exit 1
    ;;
  *) printf 'unexpected\n' >> "$DOCKER_TEST_LOG"; exit 93 ;;
esac
MOCK
chmod +x "$work/bin/docker"

export PATH="$work/bin:$PATH" DOCKER_TEST_LOG="$work/calls"
checks=0
assert_endpoint() {
  local action=$1 expected_calls=$2 expected_message=$3 output status=0
  : > "$DOCKER_TEST_LOG"
  output=$("$work/checkout/linux/$action-local-environment.sh" 2>&1) || status=$?
  if [[ $status != 1 || $(<"$DOCKER_TEST_LOG") != "$expected_calls" || $output != *"$expected_message"* ]]; then
    printf 'FAIL: %s (%s)\n%s\n' "$action" "$DOCKER_TEST_ENDPOINT" "$output" >&2
    return 1
  fi
  checks=$((checks + 1))
}

unset DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH BUILDKIT_HOST BUILDX_CONFIG BUILDX_BUILDER
for action in setup start stop remove; do
  export DOCKER_TEST_ENDPOINT=unix:///var/run/docker.sock
  assert_endpoint "$action" $'inspect\nlocal-info' 'Docker を起動してから'
  DOCKER_HOST=tcp://127.0.0.1:1 DOCKER_CONTEXT=other DOCKER_CONFIG="$work/other-config" \
    DOCKER_TLS=1 DOCKER_TLS_VERIFY=1 DOCKER_CERT_PATH="$work/other-certs" \
    BUILDKIT_HOST=tcp://127.0.0.1:1 BUILDX_CONFIG="$work/other-buildx" BUILDX_BUILDER=other \
    assert_endpoint "$action" $'inspect\nlocal-info' 'Docker を起動してから'
  DOCKER_TEST_ENDPOINT=tcp://127.0.0.1:1 \
    assert_endpoint "$action" 'inspect' 'ローカル Docker にのみ対応しています'
done
printf 'PASS: %s Docker endpoint cases\n' "$checks"
