# User Registration Runbook

## 1. 目的・対象範囲

システム運用者が専用スクリプトで、ローカル環境または AWS 公開環境のアプリケーションユーザーを登録する。一般利用者向けのサインアップ画面や登録 API は提供していない。

| アプリケーションロール | 用途                                             |
| ---------------------- | ------------------------------------------------ |
| `ADMIN`                | 設備管理者。設備・点検項目の管理と点検操作が可能 |
| `INSPECTOR`            | 点検担当者。設備の参照と点検操作が可能           |

アプリケーションロールは Web 画面・API の認可に使う。登録の実行には、ローカル DB への書き込み権限または AWS 運用者の IAM 権限が必要であり、アプリケーションロールには登録権限が含まれない。

対象は [Issue #146](https://github.com/mae134/equipment-inspection-system/issues/146) の初期ユーザー登録とする。構成の背景は [詳細設計書](../design/detailed/146-initial-user-registration-design.md) を参照する。

登録済みユーザーの削除手順は [User Deletion Runbook](user-deletion-runbook.md) を参照する。

---

## 2. 実行前提

| 対象                 | 確認事項                                                                                                                                                                                                                                                                         |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 共通                 | リポジトリを取得し、ルートディレクトリから Bash で実行する。標準入力・標準出力・標準エラーがすべて端末につながった対話セッションを使う。パイプ、リダイレクト、端末の入力記録、シェルのトレースを使用しない                                                                       |
| ローカル             | JDK 21、Maven Wrapper（`./mvnw`）、PATH 上の `java`、ビルド済みアプリケーション JAR、稼働中のローカル PostgreSQL が必要。リポジトリの Compose 構成を使用する場合は Docker Engine と Docker Compose も必要                                                                        |
| AWS 端末             | Linux で AWS CLI v2、Bash、`jq`、GNU `timeout`・`stat`、`uuidgen`、`iconv`、`mktemp`、`cat`、`rm`、`sleep`、`dirname`、`date` を利用できること。書き込み可能な tmpfs の `/dev/shm` と UTF-8 の対話端末が必要                                                                     |
| AWS 認証             | `terraform-execution` プロファイルで `terraform-execution-role` を引き受ける。アカウントは `339741260090`、リージョンは `ap-northeast-1`                                                                                                                                         |
| AWS 運用権限         | STS の本人確認、ECS サービス・タスク定義・タスクの参照、ECR イメージ参照、SSM パラメータの作成・タグ確認・削除、ECS タスク定義の登録・タグ付け・登録解除、タスク起動・停止、ECS タスク実行ロールの `iam:PassRole` が必要。調査で RDS・ログを照会する場合は対応する参照権限も必要 |
| AWS ランタイム       | 対象 ECS クラスターと Fargate サービス、CLI 対応イメージのある ECR リポジトリ、スキーマ初期化済みの RDS、既存 DB 接続用 SSM パラメータが利用可能であること。Fargate から RDS、イメージ取得、SSM とログ配信に必要な通信が可能であること                                           |
| AWS タスク実行ロール | `equipment-inspection-ecs-task-execution-role` に ECR 取得・ログ出力、DB 用および登録用パスの `ssm:GetParameter`・`ssm:GetParameters` と SecureString の復号権限が反映済みであること。登録用パラメータの作成・削除は運用者が行う                                                 |

AWS CLI のプロファイルで `cli_history` は未設定または `disabled` とし、`ca_bundle` は未設定にする。カスタムエンドポイント（`AWS_ENDPOINT_URL*`）、プロキシ、独自 CA、認証設定ファイルや認証元の上書き（`AWS_CONFIG_FILE`、`AWS_SHARED_CREDENTIALS_FILE`、Web Identity・コンテナ認証関連など）を設定した端末ではスクリプトが実行を拒否する。通常の運用プロファイルを利用できるセッションを使用する。AWS 用の必須環境変数 `USER_REGISTRATION_IMAGE_DIGEST` は第4.2節で設定する。

---

## 3. ローカルでの登録

### 3.1 JAR と DB の準備

リポジトリの Docker Compose 構成を使用する場合は、以下の手順で PostgreSQL を準備する。別途管理しているローカル PostgreSQL を使用する場合は、対象 DB の稼働を確認して JAR のビルドに進む。

1. Windows で WSL を使用する場合は、Windows 側で Docker Desktop を起動する。作業端末で次のコマンドを実行し、Docker Engine のサーバーバージョンが表示されることを確認する。

   ```bash
   docker info --format '{{.ServerVersion}}'
   ```

2. リポジトリルートで PostgreSQL サービスを起動する。すでに `docker compose ps` で `postgres` が `healthy` と確認できている場合は起動操作を省略できる。起動が必要な場合は、Compose が参照する `DB_PASSWORD` がローカルの `.env` または環境変数に設定されていることを確認する。

   ```bash
   docker compose up -d postgres
   ```

3. 同じディレクトリで状態を確認する。

   ```bash
   docker compose ps
   ```

   **期待結果** `postgres` が `healthy` になり、ホスト側ポート `5433` がコンテナ側ポート `5432/tcp` にマッピングされる。起動直後にヘルスチェックが完了していない場合は、少し待ってから状態を再確認する。

PostgreSQL の起動でアプリケーションの DB スキーマが初期化されるとは限らない。対象 DB のスキーマが未初期化の場合は、ユーザー登録の前に通常のローカル環境構築手順で初期化する。

リポジトリルートで JAR をビルドする。

```bash
./mvnw package
test -r target/equipment-inspection-system-0.0.1-SNAPSHOT.jar
```

次の方法 A または B で接続情報を設定する。以下はリポジトリの Docker Compose 構成の例。別途管理しているローカル PostgreSQL を使用する場合は、対象のポート、DB 名、ユーザー名に合わせる。

#### 方法 A. 手動で設定する

パスワード入力欄には、対象 DB の既存パスワードを入力する。入力内容は画面に表示されない。

```bash
set +x
export DB_URL='jdbc:postgresql://localhost:5433/equipment_inspection'
export DB_USERNAME='equipment_user'
IFS= read -rs -p 'Local PostgreSQL password: ' DB_PASSWORD
printf '\n'
export DB_PASSWORD
```

#### 方法 B. 既存の `.env` を読み込む

`source` はファイルの内容を Bash で実行するため、信頼できるシェル互換のローカル `.env` のみを使用する。リポジトリルートで実行する。既存の `.env` から `DB_PASSWORD` を読み込めるが、`DB_URL` と `DB_USERNAME` が含まれているとは限らない。

```bash
set +x
set -a
source .env
set +a

export DB_URL='jdbc:postgresql://localhost:5433/equipment_inspection'
export DB_USERNAME='equipment_user'
```

DB パスワードを画面に表示しない。`.env` や認証情報は Git にコミットしない。

#### 共通の確認事項

- `DB_URL` と空でない `DB_PASSWORD` は必須。`DB_URL` が未設定の場合は明示的に設定する。`DB_USERNAME` が未設定または空の場合は `equipment_user` を使う。
- URL は `jdbc:postgresql://localhost:<port>/<database>` または `127.0.0.1` の形式に限る。ポートは先頭ゼロなしの `1`〜`65535`、DB 名は 1〜63 文字で、先頭は ASCII 英数字または `_`、残りは ASCII 英数字・`_`・`-`。JDBC オプションは指定できない。実際の接続先ホストは `127.0.0.1` に固定される。
- **警告** ループバックアドレスでも SSH トンネルやポートフォワード経由でリモート DB に到達できる。指定ポートがローカル PostgreSQL またはローカル PostgreSQL コンテナの公開ポートであることを確認する。AWS DB の登録には第4章を使う。
- 登録専用モードでは Web サーバー起動、初期データ投入、スキーマ自動変更を行わない。起動には JAR 内の Spring 設定と上記 DB 設定を使う。
- どちらの方法でも第3.2節の手順で登録する。同節の `unset DB_PASSWORD` は登録コマンドの実行後に現在のシェル環境からパスワードを取り除く。次の登録試行前に `.env` を読み込み直すか、パスワードを再入力する。新しい端末では `DB_URL` と `DB_USERNAME` も再設定が必要な場合がある。

### 3.2 実行と確認

```bash
registration_rc=0
scripts/user/create-user.sh --local || registration_rc=$?
printf 'Registration exit code: %s\n' "$registration_rc"
unset DB_PASSWORD
```

1. `Local PostgreSQL target` と `Environment: LOCAL` を確認する。
2. 名前とメールアドレスを入力する。入力例は `点検担当者`、`inspector@example.com`。
3. ロールを `1`（ADMIN）または `2`（INSPECTOR）で選ぶ。
4. 登録するユーザーのパスワードを入力し、同じ値を確認欄に入力する。どちらも画面に表示されない。
5. 確認表示の名前、メールアドレス、ロール、対象 DB を照合する。`Create this user? [y/N]:` に `y` または `Y` を入力すると登録する。Enter のみで取り消す。

**期待結果** `SUCCESS: User registered.` が表示され、終了コードが `0` になる。第7章で Web ログインを確認する。

---

## 4. AWS での登録

### 4.1 認証とサービスの確認

以下の `aws_registration` 関数は、第7章・第8章の AWS 確認コマンドにも使用する。同じ Bash セッションで実行する。

```bash
aws_registration() {
  AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true aws --profile terraform-execution \
    --region ap-northeast-1 --no-cli-pager --no-cli-auto-prompt --output json "$@"
}

aws_registration sts get-caller-identity

cluster='equipment-inspection-cluster'
service='equipment-inspection-service'
registry_id='339741260090'
repository='equipment-inspection-app'

aws_registration ecs describe-services --cluster "$cluster" --services "$service" \
  --query '{Services:services[].{Status:status,Desired:desiredCount,Running:runningCount,Pending:pendingCount,TaskDefinition:taskDefinition,Exec:enableExecuteCommand,LaunchType:launchType,CapacityProviders:capacityProviderStrategy},Failures:failures}'
aws_registration rds describe-db-instances --db-instance-identifier equipment-inspection-db \
  --query 'DBInstances[].{Status:DBInstanceStatus,Public:PubliclyAccessible}'
```

- STS の `Account` が `339741260090`、`Arn` が `arn:aws:sts::339741260090:assumed-role/terraform-execution-role/` で始まることを確認する。認証先が異なる場合は操作を中止する。
- ECS サービスが `ACTIVE`、`Failures` が空、Fargate（起動タイプまたは単一の `FARGATE` キャパシティプロバイダー）、ECS Exec が無効であること。スクリプトはサービスのネットワークと、`equipment-inspection-task` の有効なタスク定義にある実行ロール、DB 用の3つの SSM 参照、ログ設定、CPU アーキテクチャも検査する。
- RDS の期待状態は `available`、`Public` は `false`。ブラウザー検証に備え、Web サービスの稼働数が希望数に達し、ALB ターゲットが正常であることを確認する。スクリプトのサービス事前検査自体は稼働数や ALB の正常性を判定しない。

### 4.2 ECR イメージの選定・確認

```bash
aws_registration ecr describe-images --registry-id "$registry_id" \
  --repository-name "$repository" \
  --query 'imageDetails[].{Digest:imageDigest,Tags:imageTags,PushedAt:imagePushedAt}'
```

1. ビルド・プッシュ記録で、登録 CLI を含むことを確認済みのコミットから `./mvnw package` で生成した JAR が、そのイメージに組み込まれたことを確認する。対象サービスと同じ CPU アーキテクチャに対応し、イメージのエントリーポイントが `java -jar app.jar` であることをビルド構成で確認する。
2. そのビルドのプッシュ時に記録された digest を一覧と照合する。タグやプッシュ日時だけで選定しない。digest と CLI 対応ビルドの対応を確認できない場合は登録を中止する。
3. 照合した digest を入力して、対象レジストリ・リポジトリの個別照会でも一致を確認する。`sha256:` に続く小文字の16進数64桁を入力する。

```bash
IFS= read -r -p 'Verified CLI image digest: ' USER_REGISTRATION_IMAGE_DIGEST
aws_registration ecr describe-images --registry-id "$registry_id" \
  --repository-name "$repository" --image-ids "imageDigest=$USER_REGISTRATION_IMAGE_DIGEST" \
  --query 'imageDetails[].{Registry:registryId,Repository:repositoryName,Digest:imageDigest}'
export USER_REGISTRATION_IMAGE_DIGEST
```

**警告** ECR の照会とスクリプトの digest 検査が確認するのはイメージの存在と識別情報まで。CLI 非対応イメージを使うと、通常の Web アプリケーションが起動して登録が完了しない可能性がある。

### 4.3 実行と確認

```bash
registration_rc=0
scripts/user/create-user.sh --aws || registration_rc=$?
printf 'Registration exit code: %s\n' "$registration_rc"
```

1. 事前検査後、名前、メール（例 `admin@example.com`）、ロール（`ADMIN` または `INSPECTOR`）を入力する。
2. パスワードを入力し、同じ値を確認欄に入力する。どちらも画面に表示されない。
3. 表示された AWS アカウント、リージョン、クラスター、本番 DB、digest、名前、メール、ロールを照合する。`Confirm CLI image and registration [y/N]:` に `y` または `Y` を入力する。Enter のみで取り消す。
4. 確定直後に表示される `Execution UUID`、`Parameter`、`Task definition` を控える。`Task ARN` は取得済みの場合に異常終了時の復旧情報として表示される。表示されない場合は第7.2節で検索する。

登録は既存サービスと同じネットワーク設定の単発 Fargate タスク1件で実行する。Web サービスの更新・停止は不要。登録時間はイメージ取得・起動・DB 接続に依存する。`RunTask` の直前から監視期限は15分で、異常時の停止・終了確認には別に最大5分の期限がある。事前検査、入力、その他の後片付けの時間は別にかかる。

**期待結果** `Registration succeeded.` が表示され、後片付けも完了すると終了コードが `0` になる。成功表示に続いて後片付けの警告が出る場合は第6章・第8章を参照する。

---

## 5. 入力仕様

| 項目           | 実装上の制約                                                                                                                                                                                     |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 名前           | Unicode コードポイントで1〜100文字。空白のみは不可。入力した名前はトリムせず保存する                                                                                                             |
| メールアドレス | 前後の空白を除去して最大255コードポイント。空欄不可。 `@` の前に文字が必要で、アプリケーションのメール形式検証を通過すること。大文字小文字は維持し、登録時の重複判定とログイン時の検索は完全一致 |
| パスワード     | 有効な Unicode で12コードポイント以上、UTF-8 で72バイト以下。空白のみは不可。前後の空白も含めて入力どおりに扱う                                                                                  |
| パスワード確認 | パスワードと完全一致。確認値の保存・AWS への送信は行わない                                                                                                                                       |
| ロール         | ローカルは `1` または `2`。AWS は大文字で `ADMIN` または `INSPECTOR` を入力する                                                                                                                  |
| 有効状態       | `active = true` を自動設定する。入力欄はない                                                                                                                                                     |

AWS の事前検証では名前とメールに有効な UTF-8 が必要で、Unicode の一般カテゴリ `C`（制御文字、書式文字など）を拒否する。メールのローカル部は空白・追加の `@`、先頭・末尾のドット、連続するドットを許さない。ドメインはドット区切りの英数字クラスと内部ハイフンからなるラベルで、ラベルの両端は英数字とする。事前検証を通過した入力もコンテナ側で再検証される。名前・メール・ロール・パスワードをまとめた JSON は UTF-8 で最大4096バイト。

---

## 6. 終了コード

スクリプトの終了コードは実行直後に取得する。別のコマンドを実行すると `$?` が上書きされるため、第3.2節・第4.3節のように保存する。

| コード | 意味                                                     | 判断                                                                                                                                          |
| ------ | -------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `0`    | 登録成功。AWS では後片付けも完了。 `--help` の表示も `0` | 登録コマンドの実行時は第7章で確認する                                                                                                         |
| `1`    | 登録失敗、または実行前提・AWS 準備／起動失敗             | 重複、DB エラー、ローカル DB 設定不備、認証・ECR 照会失敗など。AWS では確定したコンテナ終了コードのうち `0`・`2`・`3` 以外も `1` に変換される |
| `2`    | 入力エラー                                               | 引数、登録項目、AWS の digest の未設定・書式不正などを確認する                                                                                |
| `3`    | 取り消し                                                 | 確認で承認しない場合や対話入力の EOF。AWS では起動試行前など、タスク実行がない段階の処理済み中断も含む                                        |
| `4`    | AWS の登録結果不明、後片付け失敗・未確認、またはその両方 | `Registration succeeded.` やコンテナ終了結果と、後片付けの警告を個別に確認する。第8章に従い、登録結果が不明な間は再実行しない                 |

AWS は、照合済みタスクと対象コンテナが `STOPPED` で、タスクの `stopCode` が `EssentialContainerExited`、コンテナ終了コードを取得できた場合に登録結果を確定する。途中でプロセスを強制終了した場合などは、表とは異なるシェルの終了ステータスになることがある。

---

## 7. 登録結果の確認

### 7.1 アプリケーション

1. 対象環境の Web アプリケーションの `/login` を開き、登録したメールアドレスとパスワードでログインできることを確認する。メールアドレスの大文字小文字を登録時と合わせる。
2. ヘッダーに登録したユーザー名が表示されることを確認する。
3. `ADMIN` は設備の新規登録画面（`/equipment/new`）を開けることを確認する。`INSPECTOR` は設備の参照・点検画面を利用でき、設備登録などの管理操作が画面に表示されず、`/equipment/new` を直接開くと HTTP 403 になることを確認する。
4. ヘッダーの「ログアウト」を押し、ログアウト完了表示と、認証が必要なページを開くとログインを求められることを確認する。
5. 重複拒否の動作確認が必要な場合は、登録成功が確定した検証用アカウントの同じメールで確認する。期待結果は登録拒否（ローカル終了コード `1`、AWS コンテナ終了コード `1`。AWS で後片付けが完了すればシェルも `1`）。既存アカウントの名前・ロール・ログインが維持されることを確認する。

### 7.2 AWS 一時リソース

以下は参照操作。第4.1節と同じ認証先で、実行直後に確認する。

```bash
IFS= read -r -p 'Execution UUID: ' execution_uuid
parameter="/equipment-inspection/prod/user-registration/$execution_uuid/payload"
family="equipment-inspection-user-registration-$execution_uuid"
definition_arn="arn:aws:ecs:ap-northeast-1:339741260090:task-definition/$family:1"

aws_registration ssm describe-parameters \
  --parameter-filters "Key=Name,Option=Equals,Values=$parameter" \
  --query 'Parameters[].{Name:Name,Type:Type}'
aws_registration ecs list-task-definitions --family-prefix "$family" --status ACTIVE
aws_registration ecs list-tasks --cluster "$cluster" --started-by "$execution_uuid"
aws_registration ecs list-tasks --cluster "$cluster" --family "$family" --desired-status STOPPED
```

期待結果は、対象パラメータが一覧に存在せず、対象のタスク定義 ARN が ACTIVE 一覧に存在しないこと。タスク ARN は出力済みの値または一覧で見つけた値を使用する。`--started-by` は単独のフィルターとして使い、停止済み候補は family で検索する。

```bash
IFS= read -r -p 'Registration task ARN: ' task_arn
aws_registration ecs describe-tasks --cluster "$cluster" --tasks "$task_arn" \
  --query '{Tasks:tasks[].{Arn:taskArn,Cluster:clusterArn,Definition:taskDefinitionArn,Execution:startedBy,LaunchType:launchType,Exec:enableExecuteCommand,Status:lastStatus,StopCode:stopCode,Reason:stoppedReason,Containers:containers[].{Name:name,Status:lastStatus,ExitCode:exitCode}},Failures:failures}'
```

タスク ARN、クラスター、タスク定義 ARN、`startedBy` の UUID が一致し、Fargate、ECS Exec 無効、`Failures` が空で `Status` が `STOPPED` であることを確認する。目的状態（desired status）での検索や一覧が空であることだけでは、個別タスクの停止は確定できない。

---

## 8. 障害調査と復旧

### 8.1 事象別の初動

| 事象                              | 調査・対応                                                                                                                                                                                                                                                                                           |
| --------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 入力不正                          | 第5章とエラー表示を確認し、文字数と UTF-8 バイト数、ロール表記、パスワード確認を修正する。AWS の入力時点の拒否・確認前の取消しでは一時リソースを作成しない                                                                                                                                           |
| 重複メール・DB エラー             | CLI の登録失敗表示は DB エラーと重複を区別しない。対象 DB と既存アカウントを確認する。重複なら既存アカウントを確認し、新規登録が必要な場合は別のメールを使う                                                                                                                                         |
| AWS 認証失敗                      | 第4.1節の STS 確認を行い、プロファイル、セッション期限、引き受け先のアカウントとロール、第2章の端末設定を確認する                                                                                                                                                                                    |
| digest 未設定・無効・見つからない | 小文字の形式、環境変数の export、ECR のレジストリ・リポジトリを確認し、第4.2節のビルド記録と照合する。別タグへの切り替えだけで再実行しない                                                                                                                                                           |
| SSM 作成失敗                      | 運用者の作成・タグ付け権限と第7.2節のメタデータを確認する。応答が失われた場合は残存し得る。既存パラメータを上書きせず、所有権を第8.2節で照合する                                                                                                                                                     |
| ECS タスク定義登録・起動失敗      | サービスと元のタスク定義、`iam:PassRole`、タスク実行ロール、ネットワーク、ECR・SSM への到達性を確認する。起動応答が不明なら第7.2節でタスクを照合する。停止理由や対象タスクの CloudWatch Logs（`/ecs/equipment-inspection-task`、ストリーム接頭辞 `ecs/equipment-inspection-app/`）を権限内で調査する |
| タイムアウト・中断                | スクリプトが動作中なら停止確認・後片付けを待つ。AWS の `Ctrl+C`・TERM では、起動済みの照合可能なタスクの停止と状態確認を試みる。強制終了後や停止未確認時は実行 UUID を使って照合する                                                                                                                 |
| 登録結果不明                      | タスク状態、停止理由、コンテナ終了コード、保存した結果を確認する。停止後に対象 DB でメールの完全一致を確認する。タイムアウトや中断時に自動後片付けが完了しても、登録結果が不明のまま終了することがある。タスク停止でコミット済みの登録は取り消されない                                               |
| 一時リソースの後片付け失敗        | 終了コード `4` でも登録済みの場合がある。登録結果を確認し、残存したリソースのみ第8.2節の手順で処理する                                                                                                                                                                                               |

**警告** 結果不明の登録をそのまま再実行しない。ログイン成功は登録済みの確認に使えるが、ログイン失敗だけで未登録と判断しない。必要に応じて DB 閲覧権限を持つ担当者が承認済みの接続経路から、例えば次の読み取り専用クエリで対象メールを確認する。AWS RDS の外部公開は不要。対象タスクが停止済みで、対象 DB への未登録が確認でき、原因が解消してから再実行を判断する。判定できない場合は実行識別子を運用責任者に引き継ぐ。

```sql
SELECT name, email, role, active
FROM users
WHERE email = 'inspector@example.com';
```

### 8.2 所有権の照合と手動後片付け

1. 第4.1節の認証先を再確認する。実行ログから UUID、パラメータ名、タスク定義 ARN、取得できたタスク ARN を控え、第7.2節の組み立て値や照会結果と照合する。タスク ARN が不明なら `startedBy` と停止済み family の両方で探し、候補を個別に確認する。同じ UUID を `RunTask` の client token にも使う。
2. 残っている一時パラメータ、タスク定義のタグを確認する。 `UserRegistrationExecution` の値は実行 UUID とは別の所有権 UUID。同じ実行で両方が残っていれば両タグの値が一致することを確認する。タスク定義の family・リビジョン（`:1`）・ARN、`USER_REGISTRATION_PAYLOAD` の参照先、実行ログや利用可能な監査記録も照合する。片方しか残っていない場合も、実行記録と照合して所有権を確認する。名前の類似やタグの存在だけで削除しない。

   ```bash
   aws_registration ssm list-tags-for-resource --resource-type Parameter --resource-id "$parameter" \
     --query 'TagList[?Key==`UserRegistrationExecution`]'
   aws_registration ecs describe-task-definition --task-definition "$definition_arn" --include TAGS \
     --query '{Arn:taskDefinition.taskDefinitionArn,Family:taskDefinition.family,Status:taskDefinition.status,Payload:taskDefinition.containerDefinitions[].secrets[?name==`USER_REGISTRATION_PAYLOAD`].valueFrom,Ownership:tags[?key==`UserRegistrationExecution`]}'
   ```

3. 照合した登録タスクの `lastStatus` が `STOPPED` であることを確認する。自動停止できなかった実行中タスクは、所有権が確定した単発登録タスクだけを停止し、第7.2節で `STOPPED` を確認する。起動前に失敗してタスクがない場合は、起動が行われなかったことを実行記録から確認する。起動応答不明、複数候補、所有権や停止状態を確定できない場合は削除・登録解除を保留し、運用責任者に引き継ぐ。

   ```bash
   # 所有権を確認済みで、まだ停止していない登録タスクだけが対象
   aws_registration ecs stop-task --cluster "$cluster" --task "$task_arn" \
     --reason 'Manual recovery of user registration task' --query 'task.taskArn'
   ```

4. 所有権と停止を確認してから、残存する対象だけを操作する。第7.2節で ACTIVE 一覧とパラメータ一覧を再確認する。

   ```bash
   # 対象パラメータが残存している場合
   aws_registration ssm delete-parameter --name "$parameter"
   # 対象タスク定義が ACTIVE の場合
   aws_registration ecs deregister-task-definition --task-definition "$definition_arn" \
     --query 'taskDefinition.{Arn:taskDefinitionArn,Status:status}'
   ```

**警告** 一括削除を行わない。DB 接続用の `/equipment-inspection/prod/db/*`、Web サービスとそのタスク・タスク定義、他の登録実行のリソースは操作対象外。パラメータ値を取得・復号する必要はない。

---

## 9. セキュリティ上の注意

- パスワードは非表示の対話入力欄に入力する。コマンドライン引数に渡さず、認証情報をソースコード、Git、ドキュメント、共有ログに保存しない。アカウントごとに固有のパスワードを使う。DB には BCrypt ハッシュを保存する。
- AWS は実行 UUID ごとの Standard SecureString に登録情報を保存し、上書きせずに ECS secrets でコンテナへ渡す。作成時の AWS CLI 入力はアクセスを制限した `/dev/shm` 上の一時ファイルを経由する。コンテナ内の `USER_REGISTRATION_PAYLOAD` は平文の環境変数として展開されるため、AWS CLI のデバッグ、シェルのトレース、環境変数ダンプを使用しない。
- 通常終了や処理可能な異常終了では後片付けを試みる。タスクの停止またはリソース所有権を確認できない場合、対象リソースは残ることがある。強制終了ではローカルの一時ファイルも残る可能性がある。
- 登録・復旧は許可された運用者のみが実施する。ECS タスク実行ロールは登録情報を取得できるため、このロールを使用するタスク定義の登録・実行も権限管理の対象とする。
- 外部レビュー担当者にアクセスを提供する際は、運用者や既存利用者のアカウントを共有せず、レビュー用の専用デモアカウントを使用する。

---

## 10. 運用上の制約

- ECR の digest が存在しても CLI の搭載は証明できない。第4.2節のビルド記録と照合する。
- 強制終了や端末障害によって自動後片付けが実行されない場合がある。一時 SSM パラメータの自動期限切れ削除はない。
- 登録解除した ECS タスク定義は AWS に履歴として残る場合がある。後片付けの確認は対象定義が ACTIVE 一覧から外れたことを基準とする。
- ユーザー削除、無効化、パスワード再設定、ロール変更は Issue #146 の対象外。

### 10.1 Phase 6 の実機検証記録

2026年11月29日（JST）に運用者が実施した AWS 統合検証の記録。以下は当時の結果であり、現時点の AWS 環境は実行前に第4章で確認する。

| 項目             | 確認結果                                                                                                                                                                                                  |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ランタイム構築   | Terraform で51リソース作成。ECR イメージのビルドとプッシュ成功、ECS サービス安定化、ALB ターゲット正常化                                                                                                  |
| 登録・認証・認可 | ADMIN と INSPECTOR を登録し、両ユーザーでログイン成功。ロール別 UI を確認し、管理者専用 URL への権限外アクセスは HTTP 403。重複登録をコンテナ終了コード `1` で拒否                                        |
| 登録後の状態     | 一時ユーザー登録用 SSM パラメータと ACTIVE の登録用タスク定義は残存なし。環境破棄前に desired status が RUNNING の ECS タスクは1件                                                                        |
| ランタイム破棄   | Terraform で51リソース破棄、runtime state は空、persistent のリソースは維持。事後確認で RDS インスタンス、RDS スナップショット、保持された自動バックアップ、ECS クラスター、ALB、ECR リポジトリは残存なし |

AWS 検証時はシェルスクリプトの終了コードを確実に取得できていない。個別登録タスクの `STOPPED` 状態、DB 行と BCrypt ハッシュ、AWS ログ全体で認証情報が露出していないこと、継続課金がゼロであることは独立確認していない。既存の DB パスワード用 SSM パラメータは Terraform runtime 管理の対象外。

### 10.2 ローカル統合検証記録

2026年11月30日（JST）に運用者が実施したローカル統合検証の記録。以下は当時の確認結果。

| 項目 | 確認結果 |
| --- | --- |
| PostgreSQL | PostgreSQL 17 コンテナは `healthy`。ホスト側ポート `5433` がコンテナ側ポート `5432` にマッピングされていた |
| ビルド | `./mvnw package` が成功。全171件のテストが成功し、失敗・エラー・スキップは各0件。生成した JAR は読み取り可能だった |
| 手動接続設定と登録 | 手動で設定した DB 接続情報を使用し、ADMIN と INSPECTOR の登録がそれぞれシェル終了コード `0` で成功。パスワードと確認入力は画面に表示されなかった |
| ブラウザーログインと認可 | 両ユーザーがログインでき、登録した名前が正しく表示された。ADMIN のダッシュボードには設備登録ボタンが表示された。INSPECTOR のダッシュボードでは設備登録ボタンが非表示で、点検リンクが表示された。管理者専用ページへの権限外アクセスは HTTP 403 を返した |
| ログアウト | ログアウトに成功し、ログアウト完了メッセージが表示された |
| `.env` と接続設定のエラー | 既存の `.env` から `DB_PASSWORD` を読み込めた。検証時のセッションでは `.env` の読み込みだけでは `DB_URL` と `DB_USERNAME` は設定されなかった。`DB_URL` の未設定・不正、および `DB_PASSWORD` の未設定はシェル終了コード `1` で拒否された |
| 既存メールでの登録試行 | 登録済みの2件のメールアドレスを使った登録試行は、いずれもシェル終了コード `1` で失敗。その後、両ユーザーで再ログインでき、表示名とロール別 UI が維持されていた |

登録失敗メッセージは重複メールと DB エラーで共通。既存メールを使った試行結果は、想定される重複拒否の挙動と一致した。DB 行、行数、BCrypt ハッシュは手動検証で独立確認していない。

`.env` を使った手順は、既存メールでの登録試行時に確認した。新規アカウントの登録成功は手動接続設定で確認した。ログアウト後のセッション無効化は独立確認していない。手動検証の範囲は表に記載した入力・認可経路に限る。
