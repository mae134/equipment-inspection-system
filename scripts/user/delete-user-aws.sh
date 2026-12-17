#!/usr/bin/env bash

# jq の変数は jq が展開し、後片付けは trap からも実行する。
# shellcheck disable=SC2016,SC2317,SC1091

set +ax
set -euo pipefail

fail() {
  printf 'Error: %s\n' "$2" >&2
  exit "$1"
}

trap 'printf "Deletion workflow interrupted.\n" >&2; exit 3' INT TERM

(($# == 0)) || fail 2 'Use delete-user.sh --aws without additional arguments.'
for tool in aws jq timeout uuidgen python3 stat mktemp cat rm sleep dirname date; do
  command -v "$tool" >/dev/null || fail 1 "Required command missing: $tool."
done
[[ -t 0 && -t 1 && -t 2 ]] || fail 1 'AWS deletion requires an interactive terminal.'
[[ $(stat -f -c %T /dev/shm) == tmpfs && -w /dev/shm ]] ||
  fail 1 'A writable /dev/shm tmpfs is required.'

digest=${USER_DELETION_IMAGE_DIGEST:-}
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] ||
  fail 2 'Set USER_DELETION_IMAGE_DIGEST to sha256 followed by 64 lowercase hexadecimal digits.'

for setting in "${!AWS_ENDPOINT_URL@}" AWS_CA_BUNDLE AWS_DATA_PATH AWS_CONFIG_FILE \
  AWS_SHARED_CREDENTIALS_FILE AWS_CLI_HISTORY_FILE AWS_CONTAINER_CREDENTIALS_FULL_URI AWS_CONTAINER_CREDENTIALS_RELATIVE_URI \
  AWS_WEB_IDENTITY_TOKEN_FILE AWS_ACCOUNT_ID AWS_STS_REGIONAL_ENDPOINTS \
  AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWS_ROLE_ARN AWS_ROLE_SESSION_NAME \
  AWS_CONTAINER_AUTHORIZATION_TOKEN AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE \
  HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy REQUESTS_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR; do
  [[ ! -v $setting ]] || fail 1 'Remove custom AWS endpoint, proxy, credential source, and certificate overrides.'
done
export AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true AWS_PAGER='' AWS_CLI_AUTO_PROMPT=off
export AWS_MAX_ATTEMPTS=1 AWS_EC2_METADATA_DISABLED=true AWS_USE_FIPS_ENDPOINT=false AWS_USE_DUALSTACK_ENDPOINT=false
export AWS_ACCOUNT_ID_ENDPOINT_MODE=disabled AWS_CLI_FILE_ENCODING=UTF-8
umask 077
ulimit -c 0

script_dir="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/aws-cli-json.sh
source "$script_dir/../lib/aws-cli-json.sh"

readonly account=339741260090 region=ap-northeast-1 profile=terraform-execution
readonly cluster=equipment-inspection-cluster service=equipment-inspection-service
readonly container=equipment-inspection-app tag_key=UserDeletionExecution
readonly ecs="arn:aws:ecs:$region:$account" ssm="arn:aws:ssm:$region:$account:parameter"
readonly execution_role="arn:aws:iam::$account:role/equipment-inspection-ecs-task-execution-role"
readonly cluster_arn="$ecs:cluster/$cluster" service_arn="$ecs:service/$cluster/$service"
readonly registry="$account.dkr.ecr.$region.amazonaws.com"
deadline=0

clock_seconds() { date +%s; }

aws_bounded() {
  local limit=20 remaining endpoint=()
  if ((deadline)); then
    remaining=$((deadline - $(clock_seconds)))
    ((remaining > 1)) || return 124
    if ((remaining <= limit)); then limit=$((remaining - 1)); fi
  fi
  case $1 in
    sts|ecs|ssm|logs) endpoint=(--endpoint-url "https://$1.$region.amazonaws.com") ;;
    ecr) endpoint=(--endpoint-url "https://api.ecr.$region.amazonaws.com") ;;
  esac
  timeout --kill-after=1s "${limit}s" aws --profile "$profile" --region "$region" \
    --no-cli-pager --no-cli-auto-prompt --output json --cli-connect-timeout 5 --cli-read-timeout 10 "${endpoint[@]}" "$@" </dev/null
}

aws_read() {
  aws_bounded "$@" 2>/dev/null
}

# AWS 応答や解析エラーを端末へ転送しない。
json() {
  jq -cer "$@" 2>/dev/null
}

# AWS CLI の履歴に API リクエストが保存されるのを防ぐ。
for key in cli_history ca_bundle; do
  if value=$(aws_bounded configure get "$key" 2>&1); then
    [[ $key == cli_history && $value == disabled ]] ||
      fail 1 'Disable AWS CLI history and remove custom CA bundles from the AWS profile.'
  elif [[ $? != 1 || -n $value ]]; then
    fail 1 'Could not verify AWS CLI logging and certificate settings.'
  fi
done
unset value

identity=$(aws_read sts get-caller-identity) || fail 1 'Could not verify AWS caller identity.'
json --arg account "$account" --arg prefix "arn:aws:sts::$account:assumed-role/terraform-execution-role/" '
  .Account == $account and (.Arn | startswith($prefix) and (ltrimstr($prefix) | test("^[A-Za-z0-9+=,.@_-]{2,64}$")))
' <<< "$identity" >/dev/null || fail 1 'Unexpected AWS account or assumed role.'

services=$(aws_read ecs describe-services --cluster "$cluster" --services "$service") ||
  fail 1 'Could not discover the ECS service.'
service_info=$(json --arg cluster "$cluster_arn" --arg service "$service_arn" '
  def ids($prefix): type == "array" and length > 0 and (unique | length) == length
    and all(.[]; type == "string" and test("^" + $prefix + "-([a-f0-9]{8}|[a-f0-9]{17})$"));
  select(.failures == [] and (.services | length) == 1) | .services[0]
  | select(.status == "ACTIVE" and .clusterArn == $cluster and .serviceArn == $service
      and .enableExecuteCommand == false and
      ((.launchType == "FARGATE" and (.capacityProviderStrategy // []) == []) or
       ((.capacityProviderStrategy | length) == 1 and .capacityProviderStrategy[0].capacityProvider == "FARGATE")))
  | select(.networkConfiguration.awsvpcConfiguration |
      (.subnets | ids("subnet")) and (.securityGroups | ids("sg")) and
      (.assignPublicIp == "ENABLED" or .assignPublicIp == "DISABLED"))
  | {taskDefinition, network: {awsvpcConfiguration: (.networkConfiguration.awsvpcConfiguration |
       {subnets, securityGroups, assignPublicIp})}}
' <<< "$services") || fail 1 'Unexpected ECS service or network configuration.'
source_arn=$(json '.taskDefinition' <<< "$service_info")
source_prefix="$ecs:task-definition/equipment-inspection-task:"
[[ $source_arn == "$source_prefix"* && ${source_arn#"$source_prefix"} =~ ^[1-9][0-9]*$ ]] ||
  fail 1 'Unexpected application task definition ARN.'
network=$(json '.network' <<< "$service_info")

definition=$(aws_read ecs describe-task-definition --task-definition "$source_arn") ||
  fail 1 'Could not discover the application task definition.'
template=$(json --arg arn "$source_arn" --arg role "$execution_role" --arg name "$container" \
  --arg repo "$registry/$container" --arg region "$region" --arg ssm "$ssm" '
  .taskDefinition
  | select(.taskDefinitionArn == $arn and .status == "ACTIVE" and .family == "equipment-inspection-task"
      and .executionRoleArn == $role and .taskRoleArn == null and .networkMode == "awsvpc"
      and .requiresCompatibilities == ["FARGATE"] and .runtimePlatform.operatingSystemFamily == "LINUX"
      and (.runtimePlatform.cpuArchitecture == "X86_64" or .runtimePlatform.cpuArchitecture == "ARM64")
      and (.cpu | test("^[1-9][0-9]*$")) and (.memory | test("^[1-9][0-9]*$"))
      and (.containerDefinitions | length) == 1)
  | .containerDefinitions[0] as $c
  | {SPRING_DATASOURCE_URL: "/equipment-inspection/prod/db/url",
     SPRING_DATASOURCE_USERNAME: "/equipment-inspection/prod/db/username",
     SPRING_DATASOURCE_PASSWORD: "/equipment-inspection/prod/db/password"} as $db
  | select($c.name == $name and $c.essential == true and
      ($c.image | startswith($repo + ":") or startswith($repo + "@sha256:")) and
      (($c.entryPoint // []) == [] or $c.entryPoint == ["java","-jar","app.jar"]) and
      ($c.secrets | length) == 3 and
      ([$c.secrets[].name] | sort) == ($db | keys) and
      all($c.secrets[]; . as $s | .valueFrom == $db[$s.name] or .valueFrom == ($ssm + $db[$s.name])) and
      ($c.logConfiguration | .logDriver == "awslogs" and (.secretOptions // []) == [] and
        .options["awslogs-group"] == "/ecs/equipment-inspection-task" and
        .options["awslogs-region"] == $region and .options["awslogs-stream-prefix"] == "ecs"))
  | {networkMode, requiresCompatibilities, cpu, memory, runtimePlatform: (.runtimePlatform |
      {operatingSystemFamily,cpuArchitecture}), executionRoleArn,
      containerDefinitions: [($c | {name,essential,secrets: [.secrets[] | {name,valueFrom}],
        logConfiguration: {logDriver: .logConfiguration.logDriver, options: (.logConfiguration.options |
          {"awslogs-group","awslogs-region","awslogs-stream-prefix"})}})]}
' <<< "$definition") || fail 1 'Unexpected execution role, task settings, or database secret references.'

images=$(aws_read ecr describe-images --registry-id "$account" --repository-name "$container" \
  --image-ids "imageDigest=$digest") || fail 1 'Could not find the selected ECR image digest.'
json --arg digest "$digest" --arg repo "$container" --arg account "$account" '
  (.imageDetails | length) == 1 and (.imageDetails[0] |
    .imageDigest == $digest and .repositoryName == $repo and .registryId == $account)
' <<< "$images" >/dev/null || fail 1 'Unexpected ECR image metadata.'

valid_task_arn() {
  [[ $1 == "$task_prefix"* && ${1#"$task_prefix"} =~ ^[0-9a-f]{32}$ ]]
}

verified_task() {
  json --arg cluster "$cluster_arn" --arg definition "$definition_arn" \
    --arg execution "$execution" --arg arn "$1" '
    select(.failures == [] and (.tasks | length) == 1) | .tasks[0]
    | select(.taskArn == $arn and .clusterArn == $cluster and .taskDefinitionArn == $definition
        and .startedBy == $execution and .launchType == "FARGATE" and .enableExecuteCommand == false
        and (.lastStatus | IN("PROVISIONING","PENDING","ACTIVATING","RUNNING","DEACTIVATING","STOPPING","DEPROVISIONING","STOPPED")))
  '
}

observe_task() {
  local response
  response=$(aws_read ecs describe-tasks --cluster "$cluster" --tasks "$task_arn" --include TAGS) || return 1
  task_document=$(verified_task "$task_arn" <<< "$response") || return 1
  json --arg key "$tag_key" --arg value "$ownership" '
    [.tags[] | select(.key == $key)] == [{key: $key, value: $value}]
  ' <<< "$task_document" >/dev/null || return 1
  task_status=$(json '.lastStatus' <<< "$task_document")
}

pause_polling() {
  local pause=$1 remaining
  if ((deadline)); then
    remaining=$((deadline - $(clock_seconds)))
    if ((remaining < pause)); then pause=$remaining; fi
  fi
  if ((pause > 0)); then sleep "$pause"; fi
}

wait_stopped() {
  local pause=2 poll
  for ((poll=0; poll<150 && $(clock_seconds) < deadline - 1; poll++)); do
    if observe_task && [[ $task_status == STOPPED ]]; then
      launch_state=stopped
      return 0
    fi
    pause_polling "$pause"
    if ((pause < 10)); then pause=$((pause * 2)); fi
  done
  return 1
}

reconcile_task() {
  local running stopped candidates candidate delay
  # startedBy は他のフィルターと併用できないため、停止済み候補は family で調べる。
  for delay in 1 2 4 8 16; do
    if running=$(aws_read ecs list-tasks --cluster "$cluster" --started-by "$execution") &&
       stopped=$(aws_read ecs list-tasks --cluster "$cluster" --family "$family" --desired-status STOPPED) &&
       candidates=$(printf '%s\n%s\n' "$running" "$stopped" | json -cs '
         select(length == 2 and all(.[]; (.taskArns | type) == "array" and .nextToken == null))
         | [.[].taskArns[]] | unique'); then
      case $(json 'length' <<< "$candidates") in
        0) ;;
        1)
          candidate=$(json '.[0]' <<< "$candidates")
          if valid_task_arn "$candidate"; then
            task_arn=$candidate
            if observe_task; then
              launch_state=confirmed
              return 0
            fi
            task_arn=''
          fi
          ;;
        *) return 1 ;;
      esac
    fi
    pause_polling "$delay"
  done
  return 1
}

reconcile_ssm() {
  local response delay
  for delay in 1 2 4; do
    if response=$(aws_read ssm list-tags-for-resource --resource-type Parameter --resource-id "$parameter") &&
       json --arg key "$tag_key" --arg value "$ownership" '
         [.TagList[] | select(.Key == $key)] == [{Key: $key, Value: $value}]
       ' <<< "$response" >/dev/null; then
      ssm_state=confirmed
      return 0
    fi
    pause_polling "$delay"
  done
  return 1
}

reconcile_definition() {
  local response delay
  for delay in 1 2 4; do
    if response=$(aws_read ecs describe-task-definition --task-definition "$definition_arn" --include TAGS) &&
       json --arg arn "$definition_arn" --arg family "$family" --arg key "$tag_key" --arg value "$ownership" '
         .taskDefinition.taskDefinitionArn == $arn and .taskDefinition.family == $family and
         [.tags[] | select(.key == $key)] == [{key: $key, value: $value}]
       ' <<< "$response" >/dev/null; then
      definition_state=confirmed
      return 0
    fi
    pause_polling "$delay"
  done
  return 1
}

confirmed_rejection() {
  local code_pattern="^An error occurred \\((AccessDenied|AccessDeniedException|ValidationException|InvalidParameterException|InvalidParameters|ParameterLimitExceeded|ParameterAlreadyExists)\\) when calling the $2 operation:"
  [[ $1 =~ $code_pattern && $1 != *$'\n'* ]]
}

recovery_ids() {
  printf 'Stage: %s\nExecution UUID: %s\nParameter: %s\nTask definition: %s\n' "$operation" "$execution" "$parameter" "$definition_arn" >&2
}

# jq では重複キーを検出できない。個人情報とログは標準入力だけで受け渡す。
contract() {
  python3 -I -X utf8 -c '
import datetime
import json
import re
import sys
import unicodedata

def unique(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError()
        obj[key] = value
    return obj

def reject(_):
    raise ValueError()

def parse(data):
    return json.loads(data, object_pairs_hook=unique, parse_constant=reject)

def require(condition):
    if not condition:
        raise ValueError()

def fields(value, *keys):
    require(type(value) is dict and value.keys() == set(keys))

def string(value):
    require(type(value) is str)
    value.encode("utf-8", "strict")
    return value

def packed(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))

def validate_target(value):
    fields(value, "id", "name", "email", "role", "active", "updatedAt", "mode", "relatedInspections")
    require(type(value["id"]) is int and 0 < value["id"] <= 2**63 - 1)
    require(len(string(value["name"])) <= 100)
    require(0 < len(string(value["email"])) <= 255)
    require(value["role"] in ("ADMIN", "INSPECTOR"))
    active, related = value["active"], value["relatedInspections"]
    require(type(active) is bool and type(related) is bool)
    require((value["mode"], related, active) in (
        ("PHYSICAL", False, False), ("PHYSICAL", False, True),
        ("LOGICAL", True, True), ("ALREADY_PROCESSED", True, False)))
    timestamp = string(value["updatedAt"])
    require(re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]{1,9})?)?", timestamp))
    datetime.datetime.fromisoformat(timestamp)

def display(value):
    return "".join("?" if unicodedata.category(ch).startswith("C") or
                   unicodedata.category(ch) in ("Zl", "Zp") else ch for ch in str(value))

try:
    action, *args = sys.argv[1:]
    raw = sys.stdin.buffer.read().decode("utf-8", "strict")
    if action == "payload":
        operation, execution_id = args
        if operation == "inspect":
            payload = {"operation": operation, "executionId": execution_id, "email": raw}
        else:
            target = parse(raw)
            validate_target(target)
            payload = {"operation": operation, "executionId": execution_id, "confirmed": True, "target": target}
        encoded = packed(payload)
        require(len(encoded.encode("utf-8")) <= 4096)
        print(encoded)
    elif action == "page":
        page = parse(raw)
        fields(page, "events", "nextForwardToken", "nextBackwardToken")
        require(type(page["events"]) is list and len(page["events"]) <= 1)
        tokens = [string(page[key]) for key in ("nextForwardToken", "nextBackwardToken")]
        require(all(re.fullmatch(r"[A-Za-z0-9_+=./:-]{1,4096}", token) for token in tokens))
        for event in page["events"]:
            fields(event, "timestamp", "message", "ingestionTime")
            require(type(event["timestamp"]) is int and type(event["ingestionTime"]) is int)
            message = string(event["message"])
            require("\x00" not in message and 0 < len(message.encode("utf-8")) <= 16384)
        print(packed(page))
    elif action == "result":
        operation, execution_id = args
        expected, message = raw.split("\0", 1)
        result = parse(message)
        if operation == "inspect":
            fields(result, "operation", "executionId", "target")
            target = result["target"]
            validate_target(target)
            # Java String.strip() の Character.isWhitespace と同じ文字だけを除去する。
            whitespace = "\t\n\v\f\r\x1c\x1d\x1e\x1f \u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2008\u2009\u200a\u2028\u2029\u205f\u3000"
            require(target["email"] == expected.strip(whitespace))
            output = packed(target)
        else:
            fields(result, "operation", "executionId", "outcome")
            require(result["outcome"] == expected)
            output = expected
        require(result["operation"] == operation and result["executionId"] == execution_id)
        print(output)
    elif action == "display":
        target = parse(raw)
        validate_target(target)
        for label, key in (("User ID", "id"), ("Name", "name"), ("Email", "email"),
                           ("Role", "role"), ("Active", "active"), ("Updated at", "updatedAt"),
                           ("Related inspections", "relatedInspections"), ("Deletion type", "mode")):
            value = target[key]
            print(f"{label}: {display(str(value).lower() if type(value) is bool else value)}")
        print({
            "PHYSICAL": "The user record will be removed.",
            "LOGICAL": "The user will be disabled. Existing inspection records will be preserved.",
            "ALREADY_PROCESSED": "The user is already disabled. No change is expected."
        }[target["mode"]])
except (ValueError, TypeError, KeyError, OverflowError, RecursionError):
    sys.exit(1)
' "$@" 2>/dev/null
}

# ページ境界で結果を二重計上せず、ストリーム全体で結果が一意か検査する。
scan_log() {
  local stream="ecs/$container/${task_arn##*/}" token='' forward page message='' found=false i
  local -a next=()
  export -n page message
  for ((i=0; i<20; i++)); do
    page=$(aws_read logs get-log-events --log-group-name /ecs/equipment-inspection-task       --log-stream-name "$stream" --start-from-head --no-paginate "${next[@]}") || return 10
    page=$(printf '%s' "$page" | contract page) || return 1
    forward=$(json '.nextForwardToken' <<< "$page") || return 1
    if json '.events | length == 1' <<< "$page" >/dev/null; then
      [[ $found == false ]] || return 1
      # メッセージ末尾の改行もシェルのコマンド置換で落とさない。
      message=$(json -j '.events[0].message' <<< "$page"; printf '.')
      found=true
    fi
    if [[ $forward == "$token" ]]; then
      [[ $found == true ]] || return 10
      printf '%s\0%s' "$expected" "${message%.}" | contract result "$operation" "$execution"
      return
    fi
    token=$forward
    next=("--next-token=$token")
  done
  return 1
}

read_result() {
  local delay status
  for delay in 1 2 4 8 16; do
    if stage_result=$(scan_log); then return 0; else status=$?; fi
    ((status == 10)) || return 1
    pause_polling "$delay"
  done
  return 1
}

show_outcome() {
  case $stage_result in
    PHYSICAL) printf 'SUCCESS: User deleted.\n' ;;
    LOGICAL) printf 'SUCCESS: User disabled.\n' ;;
    ALREADY_PROCESSED) printf 'SUCCESS: User already processed.\n' ;;
  esac
}

verify_for_cleanup() {
  local delay
  for delay in 1 2 4; do
    if observe_task; then return 0; fi
    pause_polling "$delay"
  done
  return 1
}

finish_stage() {
  local status=$1 cleanup_failed=false
  trap '' INT TERM
  deadline=$(($(clock_seconds) + 300))

  if [[ $launch_state == attempted ]]; then reconcile_task || launch_state=ambiguous; fi
  if [[ $launch_state == confirmed ]]; then
    if verify_for_cleanup; then
      if [[ $task_status == STOPPED ]]; then
        launch_state=stopped
      else
        aws_read ecs stop-task --cluster "$cluster" --task "$task_arn"           --reason 'User deletion interrupted or timed out' >/dev/null ||
          printf 'StopTask could not be confirmed. Checking task termination.\n' >&2
        wait_stopped || :
      fi
    fi
  fi

  case $launch_state in
    attempted|confirmed|ambiguous)
      cleanup_failed=true ;;
    *)
      if [[ $ssm_state == attempted || $ssm_state == confirmed ]]; then
        if ! reconcile_ssm || ! aws_read ssm delete-parameter --name "$parameter" >/dev/null; then
          printf 'Could not verify ownership or removal of the temporary parameter.\n' >&2
          cleanup_failed=true
        fi
      fi
      if [[ $definition_state == attempted || $definition_state == confirmed ]]; then
        if ! reconcile_definition ||
           ! aws_read ecs deregister-task-definition --task-definition "$definition_arn" >/dev/null; then
          printf 'Could not verify ownership or deregistration of the temporary task definition.\n' >&2
          cleanup_failed=true
        fi
      fi ;;
  esac

  if [[ $operation == delete ]]; then
    if [[ $known == false && $launch_state != none && $launch_state != rejected ]]; then
      printf 'Deletion outcome unknown. Verify the current user state before retrying. Stopping a task does not undo committed deletion.\n' >&2
      status=4
    elif [[ $known == true && -n $stage_result ]]; then
      show_outcome
    fi
  fi
  if [[ $cleanup_failed == true || $status == 4 ]]; then
    if [[ $cleanup_failed == true ]]; then
      printf 'Cleanup incomplete or could not be confirmed.\n' >&2
    fi
    recovery_ids
    if [[ -n $task_arn ]]; then printf 'Task ARN: %s\n' "$task_arn" >&2; fi
    status=4
  fi
  deadline=0
  stage_active=false
  trap interrupted INT TERM
  return "$status"
}

on_exit() {
  local status=$1
  trap - EXIT
  if [[ $stage_active == true ]]; then
    finish_stage "$status" || status=$?
  fi
  exit "$status"
}

cancel() { printf 'Deletion cancelled.\n'; exit 3; }

interrupted() {
  printf 'Deletion workflow interrupted.\n' >&2
  if [[ $stage_active == true && $launch_state != none && $launch_state != rejected ]]; then
    exit 4
  fi
  exit 3
}

new_stage() {
  operation=$1
  execution=$(uuidgen --random) || fail 1 'Could not generate an execution identifier.'
  ownership=$(uuidgen --random) || fail 1 'Could not generate an ownership identifier.'
  local id
  for id in "$execution" "$ownership"; do
    [[ $id =~ ^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$ &&
       " ${used_ids[*]} " != *" $id "* ]] || fail 1 'Invalid or reused execution identifiers.'
    used_ids+=("$id")
  done
  parameter="/equipment-inspection/prod/user-deletion/$execution/payload"
  family="equipment-inspection-user-deletion-$execution"
  definition_arn="$ecs:task-definition/$family:1"
  ssm_state=none definition_state=none launch_state=none task_arn='' task_status=''
  known=false stage_result=''
  stage_active=true
  recovery_ids
}

run_stage() {
  local payload result request candidate exit_code
  export -n payload result
  new_stage "$1"
  payload=$(printf '%s' "$stage_input" | contract payload "$operation" "$execution") ||
    fail 2 'Invalid UTF-8 input or payload exceeds the 4096-byte SSM limit.'

  ssm_state=attempted
  if result=$( {
    printf '%s' "$payload" | json -Rs --arg name "$parameter" --arg key "$tag_key" --arg value "$ownership" '
      {Name: $name, Type: "SecureString", Tier: "Standard", Overwrite: false,
       Value: ., Tags: [{Key: $key, Value: $value}]}' |
    aws_cli_with_secure_json aws_bounded ssm put-parameter
  } 2>&1 ); then
    if json '.Version == 1 and .Tier == "Standard"' <<< "$result" >/dev/null; then ssm_state=confirmed; fi
  elif confirmed_rejection "$result" PutParameter; then
    ssm_state=rejected
  fi
  unset payload result
  [[ $ssm_state == confirmed ]] || fail 1 'Could not confirm creation of the temporary SSM parameter.'

  request=$(json --arg family "$family" --arg image "$registry/$container@$digest"     --arg parameter "$ssm$parameter" --arg key "$tag_key" --arg value "$ownership" '
    .family = $family | .tags = [{key: $key, value: $value}] |
    .containerDefinitions[0] |= (.image = $image | .command = ["--user-deletion=aws"] |
      .secrets += [{name: "USER_DELETION_PAYLOAD", valueFrom: $parameter}])' <<< "$template")
  definition_state=attempted
  if result=$(aws_bounded ecs register-task-definition --cli-input-json "$request" 2>&1); then
    if json --arg arn "$definition_arn" --arg family "$family" '
      .taskDefinition.taskDefinitionArn == $arn and .taskDefinition.family == $family
    ' <<< "$result" >/dev/null; then definition_state=confirmed; fi
  elif confirmed_rejection "$result" RegisterTaskDefinition; then
    definition_state=rejected
  fi
  [[ $definition_state == confirmed ]] || fail 1 'Could not confirm registration of the temporary task definition.'

  deadline=$(($(clock_seconds) + 900))
  launch_state=attempted
  if result=$(aws_bounded ecs run-task --cluster "$cluster" --task-definition "$definition_arn"     --launch-type FARGATE --count 1 --client-token "$execution" --started-by "$execution"     --tags "key=$tag_key,value=$ownership" --disable-execute-command --network-configuration "$network" 2>&1); then
    if json '(.tasks == []) and (.failures | type == "array" and length > 0)' <<< "$result" >/dev/null; then
      launch_state=rejected
    elif candidate=$(json 'select(.failures == [] and (.tasks | length) == 1) | .tasks[0].taskArn' <<< "$result") &&
      valid_task_arn "$candidate" && verified_task "$candidate" <<< "$result" >/dev/null; then
      task_arn=$candidate
      launch_state=confirmed
    elif json '(.tasks | type == "array" and length > 1) or
      ((.tasks | length) == 1 and (.failures | length) > 0)' <<< "$result" >/dev/null; then
      launch_state=ambiguous
    fi
  elif confirmed_rejection "$result" RunTask; then
    launch_state=rejected
  fi
  unset result
  [[ $launch_state != rejected ]] || fail 1 'ECS rejected the standalone task.'
  if [[ $launch_state == attempted ]]; then reconcile_task || launch_state=ambiguous; fi
  [[ $launch_state == confirmed ]] || fail 4 'Could not identify exactly one task for this execution.'
  wait_stopped || fail 4 'Task monitoring timed out or task ownership could not be verified.'

  exit_code=$(json --arg name "$container" '
    select(.lastStatus == "STOPPED" and .stopCode == "EssentialContainerExited") |
    select((.containers | length) == 1 and .containers[0].name == $name and .containers[0].lastStatus == "STOPPED")
    | .containers[0].exitCode | select(. == 0 or . == 1 or . == 2 or . == 3)
  ' <<< "$task_document") || fail 4 'ECS did not return a definitive Java CLI result.'
  if ((exit_code != 0)); then
    known=true
    if [[ $operation == delete && $exit_code == 1 ]]; then
      fail 1 'Deletion failed. The confirmed target may have changed; inspect it again before any new deletion.'
    fi
    fail "$exit_code" "Java CLI failed during $operation (exit $exit_code)."
  fi

  read_result || {
    if [[ $operation == delete ]]; then fail 4 'Could not verify the deletion result.'; fi
    fail 1 'Could not verify the inspection result.'
  }
  known=true
  finish_stage 0
}

unset stage_input stage_result expected task_document email
readonly task_prefix="$ecs:task/$cluster/"
used_ids=()
stage_active=false
trap 'on_exit "$?"' EXIT
trap interrupted INT TERM

printf 'AWS destination: %s / %s / %s / production database\nImage digest: %s\n'   "$account" "$region" "$cluster" "$digest"
printf 'ECR verifies digest existence only. Use an image verified to contain the deletion CLI.\n'
printf 'Before deleting, verify that the running Web service includes Phase 3 session protection.\n'
IFS= read -r -p 'Email: ' email || cancel
stage_input=$email
expected=$email
run_stage inspect
unset email
stage_input=$stage_result
expected=$(printf '%s' "$stage_input" | json '.mode')
printf '%s' "$stage_input" | contract display || fail 1 'Could not display the verified target.'
IFS= read -r -p 'Delete this user? [y/N]: ' answer || cancel
[[ $answer == y || $answer == Y ]] || cancel
run_stage delete
