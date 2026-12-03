#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT

mkdir -p "$test_dir"/{repo/scripts/user,repo/target,bin,outside/config}
launcher="$test_dir/repo/scripts/user/delete-user.sh"
jar="$test_dir/repo/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar"
cp "$script_dir/../../user/delete-user.sh" "$launcher"
ln -s "$(type -P dirname)" "$test_dir/bin/dirname"
ln -s "$(type -P cat)" "$test_dir/bin/cat"
ln -s "$(type -P bash)" "$test_dir/bin/bash"
cd "$test_dir/outside"

assert_run() {
  local expected_status="$1" expected_output="$2" status=0
  shift 2
  output="$("$@" 2>&1)" || status=$?
  if [[ $status != "$expected_status" || $output != *"$expected_output"* ]]; then
    printf 'FAIL: expected exit %s and message containing "%s", got exit %s\n' \
      "$expected_status" "$expected_output" "$status" >&2
    exit 1
  fi
}

assert_run 0 'Usage:' env -i "PATH=$test_dir/bin" "$launcher" --help
assert_run 2 'Usage:' "$launcher"
assert_run 2 'Usage:' "$launcher" --unknown
assert_run 2 'Usage:' "$launcher" --local --aws
assert_run 2 'Usage:' "$launcher" --local extra
assert_run 2 'Usage:' "$launcher" --help extra
assert_run 2 'Usage:' "$launcher" --aws extra
assert_run 1 'AWS deletion is unavailable' env -i "PATH=$test_dir/bin" "$launcher" --aws
cat >"${launcher%/*}/delete-user-aws.sh" <<'MOCK'
#!/bin/bash
[[ $# == 0 ]] || exit 99
printf 'Mock AWS launcher invoked\n'
exit 4
MOCK
assert_run 1 'AWS deletion is unavailable' env -i "PATH=$test_dir/bin" "$launcher" --aws
chmod +x "${launcher%/*}/delete-user-aws.sh"
assert_run 4 'Mock AWS launcher invoked' env "PATH=$test_dir/bin" "$launcher" --aws
assert_run 1 'Java is required' env "PATH=$test_dir/bin" "$launcher" --local

cat > "$test_dir/bin/java" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ -t 0 && -t 1 && -t 2 && ! -e /proc/self/fd/3 ]]
[[ $# == 3 && $1 == -jar && $3 == --user-deletion=local ]]
[[ $2 == "${PWD%/*}/repo/target/equipment-inspection-system-0.0.1-SNAPSHOT.jar" ]]
case "$DB_URL" in
  jdbc:postgresql://127.0.0.1:5433/equipment_inspection)
    [[ $DB_USERNAME == shell_test_user ]]
    status=0 ;;
  jdbc:postgresql://127.0.0.1:1/_data-2)
    [[ $DB_USERNAME == equipment_user ]]
    status=1 ;;
  jdbc:postgresql://127.0.0.1:65535/data)
    [[ $DB_USERNAME == equipment_user ]]
    status=2 ;;
  jdbc:postgresql://127.0.0.1:5432/data)
    [[ $DB_USERNAME == equipment_user ]]
    status=3 ;;
  *) exit 99 ;;
esac
[[ $DB_PASSWORD == $'shell-test-sentinel\nwith spaces' ]]
[[ $SPRING_CONFIG_LOCATION == classpath:/ && $LANG == C.UTF-8 ]]
[[ ! -v SPRING_DATASOURCE_URL && ! -v SPRING_APPLICATION_JSON && ! -v JAVA_TOOL_OPTIONS ]]
[[ ! -v 'spring.datasource.hikari.jdbc-url' && ! -v JDK_JAVA_OPTIONS && ! -v _JAVA_OPTIONS ]]
[[ ! -v BASH_ENV && ! -v UNRELATED_SETTING ]]
printf 'Mock Java invoked\n'
exit "$status"
MOCK
chmod +x "$test_dir/bin/java"

assert_run 1 './mvnw package' env "PATH=$test_dir/bin" "$launcher" --local
touch "$jar"

for url in '' \
  'jdbc:postgresql://example.invalid:5433/data' \
  'jdbc:postgresql://localhost:5433,example.invalid:5433/data' \
  'jdbc:postgresql://localhost:5433/data?password=sentinel' \
  'jdbc:postgresql://localhost/data' \
  'jdbc:postgresql://localhost:65536/data' \
  'jdbc:postgresql://localhost:0/data' \
  'jdbc:postgresql://localhost:05433/data' \
  'jdbc:postgresql://[::1]:5433/data' \
  'jdbc:postgresql://localhost:5433/data/extra' \
  'jdbc:postgresql://localhost:5433/' \
  'jdbc:postgresql://localhost:5433/-data' \
  "jdbc:postgresql://localhost:5433/$(printf 'x%.0s' {1..64})"; do
  assert_run 1 'DB_URL' env "PATH=$test_dir/bin" "DB_URL=$url" "$launcher" --local
  [[ $output != *sentinel* ]]
done

export PATH="$test_dir/bin:$PATH"
export DB_URL='jdbc:postgresql://localhost:5433/equipment_inspection'
assert_run 1 'Set DB_PASSWORD' env -u DB_PASSWORD "$launcher" --local
assert_run 1 'Set DB_PASSWORD' env DB_PASSWORD= "$launcher" --local
export DB_USERNAME=shell_test_user DB_PASSWORD=$'shell-test-sentinel\nwith spaces'
assert_run 1 'interactive terminal' "$launcher" --local
for redirection in '</dev/null' '>/dev/null' '2>/dev/null'; do
  printf -v command '%q --local %s' "$launcher" "$redirection"
  assert_run 1 '' script -qec "$command" /dev/null
  [[ $output != *'Mock Java invoked'* ]]
done

# 呼び出し元の設定や Bash のトレースが、Java の起動環境や出力に漏れないことを確認する。
printf '%s\n' 'spring.datasource.hikari.jdbc-url=jdbc:postgresql://example.invalid/remote' \
  > config/application.properties
printf -v command '/bin/bash -x %q --local' "$launcher"
assert_run 0 'Mock Java invoked' env \
  SPRING_DATASOURCE_URL=jdbc:postgresql://example.invalid/remote \
  SPRING_APPLICATION_JSON='{"spring":{"datasource":{"url":"remote"}}}' \
  SPRING_CONFIG_LOCATION="$PWD/config/" \
  JAVA_TOOL_OPTIONS=-Dspring.datasource.url=remote \
  JDK_JAVA_OPTIONS=-Dspring.sql.init.mode=always \
  _JAVA_OPTIONS=-Dspring.jpa.hibernate.ddl-auto=create \
  UNRELATED_SETTING=ignored \
  spring.datasource.hikari.jdbc-url=remote \
  script -qec "$command" /dev/null
[[ $output == *'Local PostgreSQL target: 127.0.0.1:5433/equipment_inspection'* ]]
[[ $output != *shell-test-sentinel* ]]

printf -v command '%q --local' "$launcher"
assert_run 1 'Mock Java invoked' env -u DB_USERNAME \
  DB_URL=jdbc:postgresql://127.0.0.1:1/_data-2 script -qec "$command" /dev/null
assert_run 2 'Mock Java invoked' env DB_USERNAME= \
  DB_URL=jdbc:postgresql://localhost:65535/data script -qec "$command" /dev/null
assert_run 3 'Mock Java invoked' env -u DB_USERNAME \
  DB_URL=jdbc:postgresql://localhost:5432/data script -qec "$command" /dev/null

echo 'PASS: delete-user argument handling, local safety checks, and Java handoff'
