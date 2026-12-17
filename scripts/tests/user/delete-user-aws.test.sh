#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/bin"

cat > "$test_dir/bin/aws" <<'MOCK'
#!/usr/bin/env python3
import json
import os
from pathlib import Path
import re
import signal
import stat
import sys

root = Path(os.environ["MOCK_STATE"])
scenario = os.environ["MOCK_SCENARIO"]
args = sys.argv[1:]
account, region = "339741260090", "ap-northeast-1"
ecs = f"arn:aws:ecs:{region}:{account}"
cluster = "equipment-inspection-cluster"
service = "equipment-inspection-service"
container = "equipment-inspection-app"
registry = f"{account}.dkr.ecr.{region}.amazonaws.com"
ssm = f"arn:aws:ssm:{region}:{account}:parameter"
role = f"arn:aws:iam::{account}:role/equipment-inspection-ecs-task-execution-role"
ids = (root / "ids").read_text().splitlines()
stage_file = root / "stage"
stage = int(stage_file.read_text()) if stage_file.exists() else 0
if "put-parameter" in args:
    stage += 1
    stage_file.write_text(str(stage))
execution, owner = ids[2*(stage-1):2*stage] if stage else ids[:2]
phase = "inspect" if stage == 1 else "delete"
fault = scenario.removeprefix(phase + "-") if scenario.startswith(phase + "-") else ""
tag = "UserDeletionExecution"
parameter = f"/equipment-inspection/prod/user-deletion/{execution}/payload"
family = f"equipment-inspection-user-deletion-{execution}"
definition = f"{ecs}:task-definition/{family}:1"
original = f"{ecs}:task-definition/equipment-inspection-task:8"
task_arn = f"{ecs}:task/{cluster}/" + str(stage) * 32
cluster_arn = f"{ecs}:cluster/{cluster}"
digest = "sha256:" + "d" * 64
network = {"subnets": ["subnet-12345678", "subnet-12345679"],
           "securityGroups": ["sg-12345678"], "assignPublicIp": "ENABLED"}
db = [{"name": f"SPRING_DATASOURCE_{key.upper()}", "valueFrom": f"/equipment-inspection/prod/db/{key}"}
      for key in ("url", "username", "password")]
logging = {"logDriver": "awslogs", "options": {"awslogs-group": "/ecs/equipment-inspection-task",
            "awslogs-region": region, "awslogs-stream-prefix": "ecs"}}
runtime = {"operatingSystemFamily": "LINUX", "cpuArchitecture": "X86_64"}
synthetic = "RAW-LOG-SECRET"

def need(condition):
    if not condition:
        (root / "mock-assertion").touch()
        sys.exit(99)

def send(**data):
    print(json.dumps(data))

def reject(api, error):
    print(f"An error occurred ({error}) when calling the {api} operation: mock", file=sys.stderr)
    sys.exit(254)

def option(key):
    need(args.count(key) == 1)
    return args[args.index(key) + 1]

def mark(key, value=""):
    (root / f"{stage}-{key}").write_text(value)

def seen(key):
    return (root / f"{stage}-{key}").exists()

def target():
    mode = {"logical": "LOGICAL", "already": "ALREADY_PROCESSED"}.get(scenario, "PHYSICAL")
    return dict(id=9223372036854775807, name="  Mock-é-\x1b\u202e User  ",
                email="Case@example.com", role="INSPECTOR", active=mode != "ALREADY_PROCESSED",
                updatedAt="2026-12-01T12:00:01.123456789", mode=mode,
                relatedInspections=mode != "PHYSICAL")

def task(stopped=True):
    status = "STOPPED" if stopped else "RUNNING"
    item = {"name": container, "lastStatus": status}
    if stopped and fault != "missing-exit":
        item["exitCode"] = {"java-failure": 1, "java-invalid": 2, "java-cancel": 3,
                            "cleanup-after-failure": 2}.get(fault, 2 if scenario == "exact-limit" else 0)
    return dict(taskArn=task_arn, clusterArn=cluster_arn, taskDefinitionArn=definition,
                startedBy=execution, launchType="FARGATE", enableExecuteCommand=False,
                lastStatus=status, containers=[item], stopCode="EssentialContainerExited",
                tags=[dict(key=tag,value=execution if fault == "task-owner" else owner)])

need(option("--profile") == "terraform-execution" and option("--region") == region)
need("--no-cli-pager" in args and "--no-cli-auto-prompt" in args and "--debug" not in args)
need(not any(secret in arg for arg in args for secret in ("RAW-LOG-SECRET", "Case@example.com", "Mock-é")))
need(not any(synthetic in value for value in os.environ.values()))
need(os.environ.get("AWS_MAX_ATTEMPTS") == "1")
service_index = next(i for i, value in enumerate(args) if value in ("configure", "sts", "ecr", "ecs", "ssm", "logs"))
category, operation = args[service_index:service_index + 2]
if category != "configure":
    endpoint = "api.ecr" if category == "ecr" else category
    need(option("--endpoint-url") == f"https://{endpoint}.{region}.amazonaws.com")
with (root / "calls").open("a") as log:
    print(f"{stage}:{operation}", file=log)

if operation == "get" and category == "configure":
    if scenario == "preflight-int":
        os.kill(int(os.environ["MOCK_LAUNCHER_PID"]), signal.SIGINT)
    if scenario == "cli-history" and args[-1] == "cli_history":
        print("enabled")
        sys.exit(0)
    sys.exit(1)
elif operation == "get-caller-identity":
    send(Account="000000000000" if scenario == "account" else account,
         Arn=f"arn:aws:sts::{account}:assumed-role/" +
         ("wrong-role" if scenario == "role" else "terraform-execution-role") + "/mock-session")
elif operation == "describe-services":
    need(option("--cluster") == cluster and option("--services") == service)
    send(failures=[], services=[] if scenario == "service" else [
        dict(status="ACTIVE", clusterArn=cluster_arn, serviceArn=f"{ecs}:service/{cluster}/{service}",
             taskDefinition=original, enableExecuteCommand=False,
             capacityProviderStrategy=[{"capacityProvider": "FARGATE"}],
             networkConfiguration={"awsvpcConfiguration": network if scenario != "bad-network" else {}})])
elif operation == "describe-task-definition":
    if option("--task-definition") == original:
        send(taskDefinition=dict(taskRoleArn=role if scenario == "bad-task-role" else None, taskDefinitionArn=original, family="equipment-inspection-task",
             status="ACTIVE", executionRoleArn="wrong" if scenario == "bad-execution-role" else role, networkMode="awsvpc",
             requiresCompatibilities=["FARGATE"], cpu="512", memory="1024", runtimePlatform=runtime,
             containerDefinitions=[dict(name=container, essential=True, image=f"{registry}/{container}:latest",
             secrets=db if scenario != "bad-secrets" else db[:2], logConfiguration=logging,
             portMappings=[{"containerPort": 8080}], healthCheck={"command": ["CMD", "false"]},
             environment=[{"name": "UNEXPECTED", "value": "ignore"}])]))
    else:
        need(option("--task-definition") == definition and option("--include") == "TAGS")
        send(taskDefinition=dict(taskDefinitionArn=definition, family=family),
             tags=[dict(key=tag, value=execution if fault in ("definition-owner", "definition-replaced") else owner)])
elif operation == "describe-images":
    need(option("--registry-id") == account and option("--repository-name") == container
         and option("--image-ids") == f"imageDigest={digest}")
    send(imageDetails=[] if scenario == "absent-image" else [dict(registryId=account, repositoryName=container, imageDigest=digest)])
elif operation == "put-parameter":
    source = option("--cli-input-json")
    need(source.startswith("file:///dev/shm/aws-cli-json."))
    path = Path(source.removeprefix("file://"))
    need(stat.S_IMODE(path.stat().st_mode) == 0o600)
    mark("file", str(path))
    data = json.loads(path.read_text())
    need(data == dict(Name=parameter, Type="SecureString", Tier="Standard", Overwrite=False,
                      Value=data["Value"], Tags=[dict(Key=tag, Value=owner)]))
    payload = json.loads(data["Value"])
    need(len(data["Value"].encode()) <= 4096)
    if stage == 1:
        need(payload == dict(operation="inspect", executionId=execution,
                             email=(root/"email").read_text()))
        if scenario == "exact-limit":
            need(len(data["Value"].encode()) == 4096)
    else:
        need(stage == 2 and (root / "confirmed").is_file()
             and (root / "1-clean-definition").is_file() and (root / "1-clean-ssm").is_file())
        need(payload == dict(operation="delete", executionId=execution, confirmed=True, target=target()))
    if fault == "ssm-reject":
        reject("PutParameter", "ParameterAlreadyExists")
    if fault in ("ssm-lost", "ssm-owner"):
        print(synthetic, file=sys.stderr)
        sys.exit(1)
    send(Version=1, Tier="Standard")
elif operation == "list-tags-for-resource":
    need(option("--resource-type") == "Parameter" and option("--resource-id") == parameter)
    send(TagList=[dict(Key=tag, Value=execution if fault in ("ssm-owner", "ssm-replaced") else owner)])
elif operation == "register-task-definition":
    data = json.loads(option("--cli-input-json"))
    need(data == dict(family=family, executionRoleArn=role, networkMode="awsvpc",
                      requiresCompatibilities=["FARGATE"], cpu="512", memory="1024", runtimePlatform=runtime,
                      tags=[dict(key=tag, value=owner)],
                      containerDefinitions=[dict(name=container, essential=True, image=f"{registry}/{container}@{digest}",
                        command=["--user-deletion=aws"], logConfiguration=logging,
                        secrets=db + [dict(name="USER_DELETION_PAYLOAD", valueFrom=ssm + parameter)])]))
    if fault in ("definition-lost", "definition-owner"):
        sys.exit(1)
    send(taskDefinition=dict(taskDefinitionArn=definition, family=family))
elif operation == "run-task":
    need(not seen("ran") and option("--task-definition") == definition and option("--cluster") == cluster)
    need(option("--count") == "1" and option("--launch-type") == "FARGATE"
         and option("--client-token") == execution and option("--started-by") == execution
         and option("--tags") == f"key={tag},value={owner}"
         and "--disable-execute-command" in args and "--enable-execute-command" not in args
         and json.loads(option("--network-configuration")) == {"awsvpcConfiguration": network})
    mark("ran")
    if fault == "run-reject":
        send(tasks=[], failures=[{"reason": "mock"}])
    elif fault in ("run-lost", "run-empty", "run-many"):
        sys.exit(1)
    else:
        send(tasks=[task(False)], failures=[])
elif operation == "list-tasks":
    need(option("--cluster") == cluster)
    if "--started-by" in args:
        need(option("--started-by") == execution and "--family" not in args and "--desired-status" not in args)
        send(taskArns=[])
    else:
        need(option("--family") == family and option("--desired-status") == "STOPPED")
        send(taskArns={"run-lost": [task_arn], "run-many": [task_arn, task_arn[:-1] + "a"]}.get(fault, []))
elif operation == "describe-tasks":
    need(option("--cluster") == cluster and option("--tasks") == task_arn and option("--include") == "TAGS")
    if fault in ("int", "term", "stop-unconfirmed") and not seen("signal"):
        mark("signal")
        os.kill(int(os.environ["MOCK_LAUNCHER_PID"]), signal.SIGINT if fault == "int" else signal.SIGTERM)
    pending = fault in ("timeout", "int", "term", "stop-unconfirmed")
    stopped = not pending or (seen("stop") and fault != "stop-unconfirmed")
    if stopped:
        mark("stopped")
    send(tasks=[task(stopped)], failures=[])
elif operation == "get-log-events":
    need(seen("stopped") and not seen("clean-ssm") and
         option("--log-group-name") == "/ecs/equipment-inspection-task" and
         option("--log-stream-name") == f"ecs/{container}/{task_arn.rsplit('/',1)[1]}" and
         "--start-from-head" in args and "--no-paginate" in args)
    tokens = [a.split("=",1)[1] for a in args if a.startswith("--next-token=")]
    need(tokens in ([], ["f/one"], ["f/two"]))
    token = tokens[0] if tokens else ""
    result = dict(operation=phase, executionId=execution)
    if phase == "inspect":
        result["target"] = target()
    else:
        result["outcome"] = target()["mode"]
    if fault == "wrong-operation":
        result["operation"] = "bogus"
    if fault == "wrong-execution":
        result["executionId"] = owner
    if fault == "wrong-email":
        result["target"]["email"] = "wrong@example.com"
    if fault == "wrong-mode":
        result["target"]["mode"] = "LOGICAL"
    if fault == "wrong-type":
        result["target"]["id"] = True
    if fault == "bad-date":
        result["target"]["updatedAt"] = "2026-02-30T00:00"
    if fault == "wrong-outcome":
        result["outcome"] = "LOGICAL"
    if fault == "unknown-field":
        result["raw"] = synthetic
    if fault == "missing-field":
        del result["target"]["active"]
    message = json.dumps(result)
    if fault == "duplicate-key":
        message = message.replace('"name":', '"name":"RAW-LOG-SECRET", "name":')
    if fault == "trailing":
        message += " {}"
    if fault == "malformed":
        message = "{ " + synthetic
    if fault == "nul-result":
        message += "\x00"
    event = dict(timestamp=1, message=message, ingestionTime=2)
    if scenario == "delay" and not seen("log-visible"):
        if token:
            mark("log-visible")
        send(events=[], nextForwardToken="f/one", nextBackwardToken="b/one")
    elif scenario == "pagination":
        events = [] if token != "f/one" else [event]
        send(events=events, nextForwardToken="f/two" if token else "f/one", nextBackwardToken="b/one")
    elif fault in ("duplicate-events", "duplicate-pages"):
        if fault == "duplicate-pages":
            send(events=[event] if token != "f/two" else [],
                 nextForwardToken="f/two" if token else "f/one", nextBackwardToken="b/one")
        else:
            send(events=[event,event], nextForwardToken="f/one", nextBackwardToken="b/one")
    elif fault == "envelope-duplicate":
        print('{"events":[],"events":[],"nextForwardToken":"f/one","nextBackwardToken":"b/one"}')
    else:
        send(events=[] if token or fault == "missing-result" else [event],
             nextForwardToken="f/one", nextBackwardToken="b/one")
elif operation == "stop-task":
    need(option("--cluster") == cluster and option("--task") == task_arn and fault != "task-owner")
    mark("stop")
    send(task=task(False))
elif operation == "delete-parameter":
    need(option("--name") == parameter and (not seen("ran") or seen("stopped") or fault == "run-reject"))
    need(fault not in ("ssm-owner", "ssm-replaced", "task-owner", "stop-unconfirmed"))
    if fault in ("cleanup-ssm", "cleanup-after-failure"):
        sys.exit(1)
    mark("clean-ssm")
elif operation == "deregister-task-definition":
    need(option("--task-definition") == definition and
         (not seen("ran") or seen("stopped") or fault == "run-reject"))
    need(fault not in ("definition-owner", "definition-replaced", "task-owner", "stop-unconfirmed"))
    if fault == "cleanup-definition":
        sys.exit(1)
    mark("clean-definition")
else:
    need(False)
MOCK

cat > "$test_dir/bin/date" <<'MOCK'
#!/bin/bash
[[ $* == +%s ]] || exit 99
read -r time < "$MOCK_STATE/clock"
printf '%s\n' "$time"
MOCK
cat > "$test_dir/bin/sleep" <<'MOCK'
#!/bin/bash
read -r time < "$MOCK_STATE/clock"
printf '%s\n' "$((time + $1))" > "$MOCK_STATE/clock"
MOCK
cat > "$test_dir/bin/uuidgen" <<'MOCK'
#!/bin/bash
[[ $* == --random ]] || exit 99
idx=0
if [[ -f $MOCK_STATE/uuid-index ]]; then read -r idx < "$MOCK_STATE/uuid-index"; fi
mapfile -t ids < "$MOCK_STATE/ids"
printf '%s\n' "$((idx+1))" > "$MOCK_STATE/uuid-index"
printf '%s\n' "${ids[idx]}"
MOCK
chmod +x "$test_dir/bin/"*
mkdir "$test_dir/missing"
ln -s "$(type -P bash)" "$test_dir/missing/bash"

python3 -u - "$script_dir/../../user/delete-user-aws.sh" "$test_dir" <<'PY'
import errno
import json
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import sys
import time
import uuid

launcher = Path(sys.argv[1]).resolve()
root = Path(sys.argv[2])
digest = "sha256:" + "d"*64
put = ("put-parameter",)
definition = put + ("register-task-definition",)
run = definition + ("run-task",)
clean = ("delete-parameter", "deregister-task-definition")
stop = ("stop-task",)
success = run + clean

def exercise(case, status, *, preflight=False, confirm=None, email="\u3000 Case@example.com \u2003",
             noninteractive=False, overrides=None, expected=((), ()), message=None, extra_args=()):
    state = root / case
    state.mkdir()
    (state / "clock").write_text("1000\n")
    ids = [str(uuid.uuid4()) for _ in range(4)]
    (state / "ids").write_text("\n".join(ids)+"\n")
    if case in ("exact-limit", "over-limit"):
        base = len(json.dumps(dict(operation="inspect", executionId=ids[0], email=""),
                              ensure_ascii=False,separators=(",",":")).encode())
        email = "é"*((4096-base)//2) + "x"*((4096-base)%2)
        if case == "over-limit":
            email += "x"
    if email is not None:
        (state/"email").write_text(email)
    env = dict(PATH=f"{root/'bin'}:/usr/bin:/bin", LANG="C.UTF-8",
               USER_DELETION_IMAGE_DIGEST=digest, MOCK_STATE=str(state), MOCK_SCENARIO=case)
    env.update(overrides or {})
    output = bytearray()
    if noninteractive:
        result = subprocess.run([launcher,*extra_args], env=env, capture_output=True, input=b"", timeout=10)
        code = result.returncode
        output.extend(result.stdout + result.stderr)
    else:
        pid, fd = pty.fork()
        if pid == 0:
            env["MOCK_LAUNCHER_PID"] = str(os.getpid())
            os.execve(launcher, [launcher], env)
        cursor = 0
        deadline = time.monotonic() + 30
        def receive():
            remaining = deadline - time.monotonic()
            assert remaining > 0 and select.select([fd], [], [], remaining)[0], (case, "timed out")
            try:
                return os.read(fd, 65536)
            except OSError as ex:
                if ex.errno == errno.EIO:
                    return b""
                raise
        def answer(prompt, value):
            nonlocal cursor
            while (i := output.find(prompt, cursor)) < 0:
                chunk = receive()
                assert chunk, (case, "prompt missing", prompt, output.decode(errors="replace"))
                output.extend(chunk)
            cursor = i + len(prompt)
            os.write(fd, value)
        try:
            if not preflight:
                answer(b"Email: ", email.encode()+b"\n" if email is not None else b"\x04")
            if confirm is not None:
                answer_text = confirm.encode()+b"\n" if confirm != "EOF" else b"\x04"
                while b"Delete this user? [y/N]: " not in output:
                    chunk = receive()
                    assert chunk, (case, output.decode(errors="replace"))
                    output.extend(chunk)
                assert (state/"1-clean-ssm").is_file() and (state/"1-clean-definition").is_file()
                assert not (state/"2-file").exists()
                assert b"9223372036854775807" in output and "Mock-é-?? User".encode() in output
                (state/"confirmed").touch()
                answer(b"Delete this user? [y/N]: ", answer_text)
            while chunk := receive():
                output.extend(chunk)
            _, result = os.waitpid(pid, 0)
            pid = None
            code = os.waitstatus_to_exitcode(result)
        finally:
            os.close(fd)
            if pid is not None:
                os.kill(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
    assert b"RAW-LOG-SECRET" not in output and b"\x1b" not in output and "\u202e".encode() not in output, case
    assert code == status, (case, code, output.decode(errors="replace"))
    assert not (state/"mock-assertion").exists(), (case, "unexpected AWS call or arguments")
    calls = (state/"calls").read_text().splitlines() if (state/"calls").exists() else []
    mutations = {*run,*clean,*stop}
    expected_calls = [f"{i}:{op}" for i, ops in enumerate(expected,1) for op in ops]
    assert [line for line in calls if line.split(":")[1] in mutations] == expected_calls, (case, calls)
    for fname in state.glob("*-file"):
        assert not Path(fname.read_text()).exists(), (case, "retained payload")
    if status == 4:
        execution = ids[2] if expected[1] else ids[0]
        assert execution.encode() in output and b"Task definition:" in output and b"Parameter:" in output
    if message:
        assert message in output, (case, "missing diagnostic", output.decode(errors="replace"))
    print("PASS:", case)

exercise("argument", 2, preflight=True, noninteractive=True, extra_args=("--local",))
exercise("tools", 1, preflight=True, noninteractive=True, overrides={"PATH":str(root/"missing")})
exercise("tty", 1, preflight=True, noninteractive=True)
for scenario, key, value, status in [
    ("missing-digest","USER_DELETION_IMAGE_DIGEST","",2),("invalid-digest","USER_DELETION_IMAGE_DIGEST","latest",2),
    ("endpoint","AWS_ENDPOINT_URL_ECS","https://invalid.example",1),("proxy","HTTPS_PROXY","x",1),
    ("credentials","AWS_ACCESS_KEY_ID","mock",1),("config","AWS_CONFIG_FILE","mock",1),
    ("ca","AWS_CA_BUNDLE","mock",1),
]:
    exercise(scenario,status,preflight=True,overrides={key:value})
for scenario in ("account","role","service","bad-network","bad-secrets","absent-image","cli-history","bad-task-role","bad-execution-role"):
    exercise(scenario,1,preflight=True)
exercise("email-eof",3,email=None)
exercise("preflight-int",3,preflight=True)
exercise("over-limit",2)
exercise("exact-limit",2,expected=(success,()))
for scenario, answer in (("refused","n"),("confirmation-eof","EOF"),("non-affirmative","yes")):
    exercise(scenario,3,confirm=answer,expected=(success,()))
for scenario, message in (("physical",b"User deleted."),("logical",b"User disabled."),
                          ("already",b"User already processed."),("pagination",None),("delay",None)):
    exercise(scenario,0,confirm="y",expected=(success,success),message=message)
for fault in ("missing-result","duplicate-events","duplicate-pages","envelope-duplicate","malformed","nul-result",
              "duplicate-key","trailing","wrong-operation","wrong-execution","wrong-email",
              "wrong-mode","wrong-type","bad-date","unknown-field","missing-field"):
    exercise("inspect-"+fault,1,expected=(success,()))
for fault in ("missing-result","malformed","wrong-execution","wrong-outcome","duplicate-pages"):
    exercise("delete-"+fault,4,confirm="y",expected=(success,success),message=b"Verify the current user state")
for phase in ("inspect","delete"):
    for fault, status, ops in (
        ("ssm-reject",1,put),("ssm-lost",1,put+clean[:1]),("ssm-owner",4,put),
        ("definition-lost",1,definition+clean),("definition-owner",4,definition+clean[:1]),
        ("run-lost",0,success),("run-empty",4,run),("run-many",4,run),("run-reject",1,success),
        ("java-failure",1,success),("java-invalid",2,success),("java-cancel",3,success),
        ("missing-exit",4,success),("cleanup-ssm",4,success),("cleanup-definition",4,success),
        ("cleanup-after-failure",4,success),("ssm-replaced",4,run+clean[1:]),
        ("definition-replaced",4,run+clean[:1]),
        ("timeout",4,run+stop+clean),("int",4,run+stop+clean),("term",4,run+stop+clean),
        ("stop-unconfirmed",4,run+stop),("task-owner",4,run),
    ):
        both = phase == "delete" or fault == "run-lost"
        exercise(f"{phase}-{fault}",status,confirm="y" if both else None,
                 expected=(success,ops) if phase == "delete" else (ops,success if both else ()),
                 message=b"inspect it again" if phase == "delete" and fault == "java-failure" else None)
PY
