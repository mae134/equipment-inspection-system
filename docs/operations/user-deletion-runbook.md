# User Deletion Runbook

## 1. 目的・対象範囲

システム運用者が、ローカルまたは AWS 公開環境で登録済みの `ADMIN`・`INSPECTOR` を削除する。関連点検記録の有無に応じて物理削除または論理削除を行い、点検履歴と結果を保持する。アプリケーションのロールに削除権限は含まれない。設計は [Issue #169 の詳細設計書](../design/detailed/169-user-deletion-design.md) を参照する。

---

## 2. 実行前提

| 対象 | 確認事項 |
| --- | --- |
| 共通 | リポジトリルートで Bash を使用する。標準入力・標準出力・標準エラーをすべて端末につなぎ、トレース・端末入力記録を無効にする |
| ローカル | Java 21、Maven Wrapper、パッケージ済みの JAR、初期化済み PostgreSQL、対象 DB を照会・更新・削除できる接続権限 |
| AWS | AWS CLI、`jq`、Python 3、GNU `timeout`・`stat`、`uuidgen`、`mktemp`、`cat`、`rm`、`sleep`、`dirname`、`date`、書き込み可能な `/dev/shm` の tmpfs |
| AWS 運用権限 | 正規プロファイルと引受ロール。STS・ECR・ECS・CloudWatch Logs の照会、SSM の作成・タグ照会・削除、ECS の登録・タグ付け・実行・停止・登録解除、タスク実行ロールの `iam:PassRole` |
| AWS 実行環境 | Fargate から ECR、CloudWatch Logs、SSM、非公開 RDS に到達できること。DB スキーマが初期化済みで、タスク実行ロールに既存 DB と削除用 SSM パスの読み取り・復号権限があること |

---

## 3. ローカルでの削除

### 3.1 JAR と DB の準備

Windows で WSL を使う場合は Windows 側で Docker Desktop を起動する。リポジトリの Compose 構成を使う場合は、ローカル用の `DB_PASSWORD` が設定済みであることを確認して、リポジトリルートで確認する。既存の `postgres` が `healthy` なら起動操作は省略できる。

```bash
docker info --format '{{.ServerVersion}}'
docker compose ps
```

停止中で起動が必要な場合は次を実行する。`healthy` とホスト側 `5433` からコンテナ側 `5432/tcp` への割り当てを確認する。

```bash
docker compose up -d postgres
docker compose ps
```

別途管理しているローカル PostgreSQL を使う場合はその稼働を確認する。PostgreSQL の起動だけではアプリケーションのスキーマが初期化されるとは限らない。初期化が必要な場合は [ローカル環境構築手順](../development/docker-compose.md) を参照する。削除専用起動では Web サーバー、初期データ投入、スキーマ自動変更を無効にする。

```bash
./mvnw package
test -r target/equipment-inspection-system-0.0.1-SNAPSHOT.jar
```

接続設定例は Compose 構成用。別途管理する DB ではポート・DB 名・ユーザー名を合わせる。パスワード欄では対象 DB の既存パスワードを非表示で入力する。

```bash
set +x
export DB_URL='jdbc:postgresql://localhost:5433/equipment_inspection'
export DB_USERNAME='equipment_user'
IFS= read -rs -p 'Local PostgreSQL password: ' DB_PASSWORD
printf '\n'
export DB_PASSWORD
```

信頼できるシェル互換のローカル `.env` で設定する場合は [登録ランブックの接続設定](user-registration-runbook.md) を参照する。削除ランチャーは `.env` を自動で読み込まない。

- `DB_URL` と空でない `DB_PASSWORD` は必須。`DB_USERNAME` が空または未設定なら `equipment_user` を使用する。
- JDBC URL のホストは `localhost` または `127.0.0.1`。ポートは先頭ゼロなしの `1`〜`65535`。DB 名は先頭が ASCII 英数字か `_`、残りが ASCII 英数字、`_`、`-` の1〜63文字。複数ホスト・URL オプションは不可。実際の接続先ホストは `127.0.0.1` に固定される。
- **警告** ループバック形式でもポート転送先がリモート DB である可能性がある。ホストの待ち受け元と DB の実体を確認し、意図したローカル DB に直接接続する。

### 3.2 実行と確認

```bash
deletion_rc=0
scripts/user/delete-user.sh --local || deletion_rc=$?
printf 'Deletion exit code: %s\n' "$deletion_rc"
unset DB_PASSWORD
```

1. `Local PostgreSQL target` と `Environment: LOCAL` を確認する。
2. 対象メールを入力する。入力例は `inspector@example.com`。対象ユーザーのパスワード入力欄はない。
3. ID、名前、メール、ロール、有効状態、更新日時、関連点検記録、削除方式を確認する。意図した対象と方式であれば `Delete this user? [y/N]:` に `y` または `Y`。Enter のみ、拒否、EOF は取り消しになる。
4. 第5章の結果表示と第6章の終了コードを確認する。再実行時は DB パスワードを再入力する。

---

## 4. AWS での削除

### 4.1 認証と稼働中の Web サービス

固定の運用プロファイルは `terraform-execution`、リージョンは `ap-northeast-1`、アカウントは `339741260090`。AWS CLI 履歴は未設定か `disabled` とし、プロファイルの `ca_bundle` と環境変数による独自エンドポイント・プロキシ・CA・認証元の上書きを外す。アクセスキーなどを直接 export したセッションは使用しない。

次の補助関数と変数は第8章でも使用する。同じ端末で実行する。

```bash
aws_deletion() {
  AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true aws --profile terraform-execution \
    --region ap-northeast-1 --no-cli-pager --no-cli-auto-prompt --output json "$@"
}

cluster='equipment-inspection-cluster'
service='equipment-inspection-service'
account='339741260090'
repository='equipment-inspection-app'

aws_deletion sts get-caller-identity
aws_deletion ecs describe-services --cluster "$cluster" --services "$service" \
  --query '{Services:services[].{Status:status,Desired:desiredCount,Running:runningCount,Pending:pendingCount,Definition:taskDefinition},Failures:failures}'
aws_deletion ecs list-tasks --cluster "$cluster" --service-name "$service" --desired-status RUNNING
```

STS のアカウントと `arn:aws:sts::339741260090:assumed-role/terraform-execution-role/` で始まる ARN を照合する。STS は誤操作防止の照合であり、IAM の実効権限を網羅的に確認するものではない。ECS サービスが `ACTIVE`、稼働数が希望数に達し、ALB ターゲットが正常であることを確認する。ALB の照会方法は [AWS Emergency Stop Runbook](aws-emergency-stop-runbook.md) を参照する。

表示された **Web サービスのタスク** の ARN を確認し、稼働中の実 digest を照会する。

```bash
IFS= read -r -p 'Running web task ARN: ' web_task
aws_deletion ecs describe-tasks --cluster "$cluster" --tasks "$web_task" \
  --query '{Tasks:tasks[].{Arn:taskArn,Status:lastStatus,Definition:taskDefinitionArn,Images:containers[].{Name:name,Digest:imageDigest}},Failures:failures}'
```

Web タスクの digest とデプロイ・ビルド記録を照合し、そのビルドに Phase 3 の `IdentifiedUserDetails` と `ActiveUserFilter` が含まれることを確認する。複数の Web タスクがある場合は全タスクを確認する。削除用イメージの digest は、現在の Web サービスのセッション保護を証明しない。確認できない間は削除を実施しない。

### 4.2 削除 CLI 用の digest

削除 CLI を含むことを確認済みのビルド記録から、対象レジストリへの push 時に記録された digest を選ぶ。タグだけで選定しない。Web サービスから引き継ぐ CPU アーキテクチャに対応することを確認する。digest は `sha256:` と小文字16進数64桁。

```bash
IFS= read -r -p 'Verified deletion image digest: ' USER_DELETION_IMAGE_DIGEST
aws_deletion ecr describe-images --registry-id "$account" --repository-name "$repository" \
  --image-ids "imageDigest=$USER_DELETION_IMAGE_DIGEST" \
  --query 'imageDetails[].{Registry:registryId,Repository:repositoryName,Digest:imageDigest}'
export USER_DELETION_IMAGE_DIGEST
```

ECR の照会で確認できるのは対象リポジトリ内のイメージの存在と識別情報まで。ランチャーは既存のタスク定義、タスク実行ロール、DB 用 SSM 参照、ログ設定と Fargate ネットワーク構成を検証する。Web サービスは更新・停止せず、ECS Exec は無効のまま単発タスクを起動する。

### 4.3 二段階の実行

```bash
deletion_rc=0
scripts/user/delete-user.sh --aws || deletion_rc=$?
printf 'Deletion exit code: %s\n' "$deletion_rc"
```

1. AWS の接続先と digest を照合し、対象メールを入力する。
2. **照会段階（`inspect`）** は DB を読み取り、対象と方式を確認する。タスクの停止、成功結果、後片付けが確認できた場合に対象が表示される。照会の失敗や後片付け失敗時は削除段階へ進まない。
3. 対象と方式を照合する。実行する場合のみ `Delete this user? [y/N]:` に `y` または `Y` を入力する。AWS の確認入力は完全一致。Enter のみ、拒否、EOF で取り消す。
4. **削除段階（`delete`）** は別の実行 UUID で起動し、照会時の対象と方式をロック後に再確認する。状態が変化している場合は削除を中止する。終了コードと、表示された段階別の復旧識別子を確認する。

各段階の起動・結果監視の期限は15分、異常時の停止確認と後片付けの期限は別に5分。実行時間はタスク起動、DB 接続、ログ反映に依存する。

---

## 5. 入力仕様・削除方式

メールは Java の `String.strip()` で前後の空白を除去し、最大255コードポイントのメール形式を検証する。大文字小文字を保持し、DB を完全一致で検索する。対象ロールは `ADMIN` と `INSPECTOR`。

| 対象状態 | 方式 | 成功表示 |
| --- | --- | --- |
| 関連点検記録なし。有効・無効いずれも対象 | `PHYSICAL`。ユーザー行を削除 | `SUCCESS: User deleted.` |
| 関連点検記録あり、かつ有効 | `LOGICAL`。`active=false` に更新し、ID、履歴・結果を保持 | `SUCCESS: User disabled.` |
| 関連点検記録あり、かつ無効 | `ALREADY_PROCESSED`。更新日時を含めて変更なし | `SUCCESS: User already processed.` |

---

## 6. 終了コード

スクリプト直後の `$?` を、第3.2節・第4.3節のように保存する。

| コード | 意味 |
| --- | --- |
| `0` | 削除成功、処理済み、または `--help`。AWS の通常成功は後片付け完了も含む |
| `1` | 対象不存在、DB や実行前提の不備、確定した処理失敗など。照会の結果ログ不正・欠落も、後片付け成功時は `1` |
| `2` | 引数・入力・digest 書式などの不正 |
| `3` | 確認拒否、EOF、または AWS でタスク実行前に捕捉した中断など |
| `4` | AWS の結果不明、後片付け失敗・未確認、またはその両方。後片付け失敗が優先し、削除成功表示と `4` が両立する場合もある |

AWS の無効メール・不存在はそれぞれ `Java CLI failed during inspect (exit 2).` と `Java CLI failed during inspect (exit 1).` のような共通エラーとして表示される。コード `1` には他の失敗も含まれる。

---

## 7. 削除結果の確認

- 検証用アカウントで削除前にログイン済みの別ブラウザーを用意する。削除後に保護された画面へ移動し、ログインに戻ることを確認する。無効な既存セッションでの `/api/**` へのアクセスは HTTP 401。新規ログインも拒否されることと、対象外のユーザーで引き続きログインできることを確認する。
- 論理削除の場合は対象外の運用確認用ユーザーで既存の点検履歴と結果が表示されることを確認する。権限のある担当者は第8章の照会でユーザーの状態と点検の参照 ID を確認できる。
- 同一メールの再登録を必要とする検証では物理削除を確定してから [登録手順](user-registration-runbook.md) を使う。再登録時の ID は新しくなり、旧 ID のセッションは復活しない。論理削除された行が残るメールは一意制約により再登録できない。
- AWS では照会・削除それぞれについて、第8章の識別子で対象タスクの `STOPPED`、一時パラメータの不在、タスク定義が `ACTIVE` 一覧から外れたことを確認する。正常時にタスク ARN の出力がなければ実行 UUID から候補を特定する。

---

## 8. 障害調査と復旧

| 事象 | 初動 |
| --- | --- |
| 事前検査失敗 | Java・JAR・TTY・DB 接続情報、または AWS 認証・サービス・digest を第2〜4章で確認する |
| 照会失敗・入力不正 | 終了コードと段階を確認し、入力・接続・ログアクセスを調べる。削除段階が起動していないことを確認する |
| 削除時の対象変化 | 名前・ロール・状態・更新日時・関連記録の有無が変化すると削除を中止する。結果が確定した失敗で作業を継続する場合は、変更後の対象を照会して改めて判断する |
| タイムアウト・中断・後片付け失敗 | 自動後片付けが終わるまで待ち、段階別の実行 UUID と残存識別子を控える。実行状態は以下の手順で確認する |
| 削除結果不明 | 停止でコミット済みの削除は取り消されない。停止と現在の DB 状態、必要な後片付けを確認するまで再実行しない |

### 8.1 段階別の確認

`Stage: inspect` と `Stage: delete` は別実行。出力された各 `Execution UUID`、`Parameter`、`Task definition`、表示された場合は `Task ARN` を対応づける。第4.1節の STS 照合を再実施し、以下を**段階ごとに**実行する。

```bash
IFS= read -r -p 'Execution UUID for this stage: ' execution_uuid
parameter="/equipment-inspection/prod/user-deletion/$execution_uuid/payload"
family="equipment-inspection-user-deletion-$execution_uuid"
definition_arn="arn:aws:ecs:ap-northeast-1:$account:task-definition/$family:1"

aws_deletion ecs list-tasks --cluster "$cluster" --started-by "$execution_uuid"
aws_deletion ecs list-tasks --cluster "$cluster" --family "$family" --desired-status STOPPED
aws_deletion ecs list-task-definitions --family-prefix "$family" --status ACTIVE
aws_deletion ssm describe-parameters \
  --parameter-filters "Key=Name,Option=Equals,Values=$parameter" \
  --query 'Parameters[].{Name:Name,Type:Type}'
```

```bash
IFS= read -r -p 'Task ARN for this stage: ' task_arn
aws_deletion ecs describe-tasks --cluster "$cluster" --tasks "$task_arn" --include TAGS \
  --query '{Tasks:tasks[].{Arn:taskArn,Cluster:clusterArn,Definition:taskDefinitionArn,Execution:startedBy,LaunchType:launchType,Exec:enableExecuteCommand,Status:lastStatus,StopCode:stopCode,ExitCodes:containers[].exitCode,Tags:tags},Failures:failures}'
aws_deletion ecs describe-task-definition --task-definition "$definition_arn" --include TAGS \
  --query '{Arn:taskDefinition.taskDefinitionArn,Status:taskDefinition.status,Tags:tags,Payload:taskDefinition.containerDefinitions[].secrets[?name==`USER_DELETION_PAYLOAD`].valueFrom}'
aws_deletion ssm list-tags-for-resource --resource-type Parameter --resource-id "$parameter" \
  --query 'TagList[?Key==`UserDeletionExecution`]'
```

照合対象は ARN、クラスター、task definition、`startedBy`、Fargate、ECS Exec 無効、削除専用パラメータ参照、タグ `UserDeletionExecution`。タグの値は実行 UUID とは別の所有権 UUID。同じ段階に属する現存リソース間で一致し、実行記録や許可された監査記録でも所有を確認できること。タグの存在、名前の類似、検索結果が空であることだけで所有や停止を判断しない。

### 8.2 手動後片付け

所有権を確定できた単発タスクがまだ動作中であれば、対象 ARN のみを停止し、停止完了を待つ。

```bash
aws_deletion ecs stop-task --cluster "${cluster:?}" --task "${task_arn:?}" \
  --reason 'Manual recovery of user deletion task' --query 'task.taskArn' &&
  aws_deletion ecs wait tasks-stopped --cluster "${cluster:?}" --tasks "${task_arn:?}"
```

停止操作を行った場合は、待機コマンドが成功してから第8.1節の照会を行う。すでに停止していた場合も、対象タスクの `lastStatus` が `STOPPED` であることを同じ照会で明示的に確認する。待機または停止状態の確認に失敗した場合は、後片付けを行わない。

所有権と `STOPPED` を確認した後、残っている対象だけを処理する。起動前の失敗時は、タスクが作成されていないことを実行記録で確認する。候補が複数ある場合、起動応答が不明なままの場合、所有権や停止を確認できない場合は保留し、運用責任者に引き継ぐ。

```bash
# 対象パラメータが残存している場合
aws_deletion ssm delete-parameter --name "${parameter:?}"
# 対象タスク定義が ACTIVE の場合
aws_deletion ecs deregister-task-definition --task-definition "${definition_arn:?}" \
  --query 'taskDefinition.{Arn:taskDefinitionArn,Status:status}'
```

第8.1節の読み取り照会で再確認する。Web サービス、DB 接続用の `/equipment-inspection/prod/db/*`、登録用パラメータ、他段階・他実行のリソースは操作対象外。

### 8.3 現在のユーザー状態

結果不明の場合、ログイン失敗だけで削除済みと判定しない。承認された読み取り専用の接続経路で、例えば次を照会する。削除前に照合した ID とメールを使用する。物理削除後に同じメールが別 ID で登録されている可能性がある。

```sql
SELECT id, name, email, role, active, updated_at
FROM users
WHERE id = 123 OR email = 'inspector@example.com';

SELECT id, user_id
FROM inspection
WHERE user_id = 123;
```

対象の状態、直前の確認内容、後片付け結果を突き合わせ、変更の要否を判断する。結果を確定できない間は削除を再実行しない。

---

## 9. セキュリティ上の注意

- 認証情報は引数、ソースコード、Git、文書、共有ログに記録しない。AWS の SecureString は段階ごとの専用パスに一時保存し、コンテナへ環境変数として展開される。ペイロードや DB 用 SSM パラメータ値の復号・表示は復旧に不要。
- 構造化照会結果には氏名やメールなどが含まれ得る。CloudWatch Logs を調べる場合は許可された担当者が対象タスクの `/ecs/equipment-inspection-task` 内の `ecs/equipment-inspection-app/<task-id>` だけを参照し、未加工のログを転記しない。Terraform 上の保持期間は7日。Phase 6 で実際の保持期間と包括的なアクセス権限は独立確認していない。
- 検証では専用アカウントを使用し、対象外の本番利用者や業務データを変更しない。

---

## 10. 運用上の制約・実環境検証記録

既に処理中のリクエストは強制終了しない。強制終了や端末・マシン障害では一時リソースが残り得る。登録解除済みのタスク定義は AWS の履歴に残る場合がある。

### 10.1 Phase 4・5 の記録

| 範囲 | 確認結果 |
| --- | --- |
| Phase 4 ローカル実機 | 隔離 PostgreSQL 16.15 と PTY で ADMIN・INSPECTOR の物理削除、履歴ありの論理削除と再実行、履歴のない無効ユーザーの物理削除、不存在・不正メール・確認拒否・EOF を確認 |
| Phase 4 整合性と回帰 | 対象外ユーザー、点検履歴・結果、外部キーを保持。削除専用起動で Web 非起動、初期データ・スキーマの変更なし。既存登録を確認。ローカルシェルモック34件成功 |
| Phase 5 自動検証 | AWS 削除モック98件、Maven 231件成功（失敗・エラー・スキップ各0件）、Checkstyle 違反0件。Spotless、Bash 構文、新規シェルの ShellCheck、Terraform fmt・validate が成功 |

通常の Compose 開発 DB に対する手動ブラウザー削除検証は未実施。これらは Phase 7 の文書検証とは別の記録。

### 10.2 Phase 6 AWS 検証記録

2026年12月3日（JST）に運用者が実施した記録。実行前の環境状態は第4章の手順で改めて確認する。

| 項目 | 確認結果 |
| --- | --- |
| 環境準備 | RDS PostgreSQL 18.3。Terraform runtime の51リソースを復元し、検証済みイメージをビルドして ECR に push。ECS サービスは安定し、ALB ターゲットは正常 |
| 登録・認証・認可 | ADMIN・INSPECTOR の登録とログイン、ロール別 UI を確認。両ロールの物理削除と点検履歴を持つ INSPECTOR の論理削除は終了コード `0`。削除・無効化後の新規ログイン拒否と既存セッション失効、物理削除後の同一メール再登録と旧セッション拒否を確認 |
| 再実行・拒否 | 論理削除の再実行は方式 `ALREADY_PROCESSED`、結果 `SUCCESS: User already processed.`、終了コード `0`。不存在・不正メールは照会でそれぞれ `1`・`2`。確認拒否は `3`。対象外の管理者はログインでき、点検履歴と結果詳細を引き続き閲覧できた |
| DB 照会 | 削除前後に一時 ECS タスクから読み取り専用 SQL を実行。検証済みの非カスケード FK `inspection.user_id → users.id`、物理削除行の不在、論理削除行の `active=false`、対象外管理者の `active=true`、点検の元ユーザー ID 参照、再実行前後で更新日時が同一であることを確認。DB 確認タスクは停止し、タスク定義を登録解除、ローカルの一時ファイルを削除した |
| 後片付け・継続稼働 | 登録・削除用の一時 SSM パラメータと ACTIVE の一時タスク定義は残存なし。RUNNING の目的状態一覧には既存 Web タスクのみで、タスク ID、定義リビジョン、digest は元のまま。希望1・稼働1・保留0、ALB ターゲットは正常を維持 |
| 環境破棄 | Terraform runtime の51リソースを破棄し、runtime state は空。persistent state は元の10エントリー（管理リソース7、データソース3）を保持。RDS インスタンスは見つからず、ECS クラスターは INACTIVE。ALB・ECR の一覧は空。対象 DB の手動スナップショットと保持された自動バックアップは見つからなかった |

### 10.3 既知の問題・確認範囲

- AWS 検証中、Whitelabel Error（status 999）が1回発生した。再現できず、原因は不明。
- Phase 6 の手動検証ではロールごとの直接 URL 認可を確認していない。無効メールや不存在の照会エラーは AWS ランチャーの共通の Java CLI 失敗メッセージとして表示される。
- 実効 IAM 境界の包括的監査は未実施。既存の広い IAM 権限と MFA 強制の見直しは後続セキュリティレビューで扱う。実際の CloudWatch Logs 保持と包括的なアクセス権限、AWS ログ全体での機密情報の不在、継続課金がゼロであることは独立確認していない。
