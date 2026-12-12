# ローカル PostgreSQL と Docker Compose の技術ガイド

このガイドは PostgreSQL を Docker で起動し、アプリを Ubuntu のホスト側で動かす開発者向け。標準の起動方法は [アプリと PostgreSQL の全体 Compose](full-compose.md) を参照。

## 構成と接続先

- Docker Desktop の WSL 2 エンジンにある Compose プロジェクトで、`postgres:17` の `postgres` サービスだけを運用する。
- DB はコンテナ内の `5432` で待ち受け、ホストの `127.0.0.1:${LOCAL_DB_PORT:-5433}` に公開する。アプリケーションは Ubuntu 上で、IPv4 の `127.0.0.1:${LOCAL_HTTP_PORT:-8080}` に待ち受ける。
- DB 名は `equipment_inspection`、ユーザーは `equipment_user`。必要な場合は Ubuntu から `psql -h 127.0.0.1 -p 5433 -U equipment_user -d equipment_inspection -W` で接続する。設定で DB ポートを変えた場合は同じ値を使い、パスワードはプロンプトから入力する。
- Compose の操作はリポジトリルートの Ubuntu ターミナルで行う。既定の Docker コンテキストと `/var/run/docker.sock` を使う。

## 準備とリポジトリの取得

Windows 11 の WSL 2 Ubuntu 24.04 LTS を使用する。Windows 側で WSL を有効にし、Docker Desktop の `Settings → Resources → WSL Integration` で対象の Ubuntu を有効にする。 [Microsoft の WSL 手順](https://learn.microsoft.com/ja-jp/windows/wsl/install)・[Docker Desktop の WSL 統合手順](https://docs.docker.com/desktop/features/wsl/)

**Ubuntu（Bash）** で、不足しているツールを Ubuntu の公式パッケージから導入する。Maven は同梱の Maven Wrapper を使う。

```bash
sudo apt update
sudo apt install git openjdk-21-jdk postgresql-client-16 bash coreutils util-linux iproute2 mawk sed curl unzip ca-certificates
```

`java` と `javac` が 21、`psql` と `pg_isready` が 16 以上であることを確認する。ランチャーは `timeout`、`flock`、`ss`、`awk`、`curl` を使う。

```bash
java -version
javac -version
psql --version
pg_isready --version
command -v timeout flock ss awk curl
```

新規に取得する場合は、下の `--branch` の値を案内されたブランチまたはタグに置き換え、**Ubuntu（Bash）** で実行する。既存のチェックアウトを使う場合は、新たにクローンする代わりにそのディレクトリを開く。

```bash
git clone --branch '案内されたブランチまたはタグ' https://github.com/mae134/equipment-inspection-system.git &&
  cd equipment-inspection-system &&
  ./mvnw --version
```

## 設定と永続化

| 変数 | 用途 |
| --- | --- |
| `DB_PASSWORD` | ローカル DB のパスワード。既存ボリュームでは作成時の値を使用 |
| `LOCAL_DB_PORT` | ホスト側のポート。未指定時は `5433` |
| `LOCAL_HTTP_PORT` | アプリ側のポート。未指定時は `8080` |
| `APP_SEED_DEMO_DATA` | 新規 DB の合成業務データ。ローカル既定は `true`、標準構成では `false` |

`.env` は DB 専用環境の設定ファイル。全体 Compose の `.env.full` とは別に管理する。既存の `.env` と DB パスワードは保持する。既存ボリュームがあり元の設定が見つからない場合は、起動せずに復旧を優先する。新規環境ではリポジトリルートで次を実行し、テキストエディターで `.env.example` の書式に従って `DB_PASSWORD` を設定する。パスワードをコマンド履歴や共有ログに残さない。

```bash
test -e .env || (umask 077; cp -n -- .env.example .env)
```

### 起動前に接続先と所有元を確認する

`DOCKER_HOST`、`DOCKER_CONTEXT`、`DOCKER_CONFIG`、`COMPOSE_*`、`DB_PASSWORD`、`LOCAL_DB_PORT` を別途エクスポートしている場合は、専用の端末で解除する。`.env` に Docker や Compose の上書き設定を入れない。以下は **Ubuntu（Bash）** のリポジトリルートで実行する。

```bash
docker --context default context inspect default --format '{{.Endpoints.docker.Host}}'
docker --context default compose version
docker --context default compose ps -a
```

接続先が `unix:///var/run/docker.sock` であることを確認する。Compose プロジェクト名は通常、作業ディレクトリ名に基づく。作業コピーを分離する場合は、小文字英数字とハイフンで構成される別のディレクトリ名と空きポートを選ぶ。以下の `equipment-inspection-system` はプロジェクト名の例なので、自分のプロジェクト名に置き換える。

```bash
pwd -P
project=equipment-inspection-system
docker --context default ps -a --filter "label=com.docker.compose.project=$project" --format '{{.ID}} {{.Names}} {{.Label "com.docker.compose.project.working_dir"}} {{.Label "com.docker.compose.project.config_files"}}'
docker --context default volume ls --filter "name=^${project}_postgres-data$"
docker --context default network ls --filter "name=^${project}_default$"
```

コンテナがある場合は、作業ディレクトリと Compose ファイルのラベルが現在のチェックアウトを指すことを確認する。次のコマンドで既存の PostgreSQL コンテナを確認し、`/var/lib/postgresql/data` のマウントが想定の `<プロジェクト名>_postgres-data` であることを照合する。ボリュームやネットワークがある場合は、それぞれの Compose プロジェクトラベルが `$project` と一致することも確認する。存在するリソースに対してだけ実行する。

```bash
docker --context default inspect --format '{{range .Mounts}}{{println .Name .Destination}}{{end}}' "${project}-postgres-1"
docker --context default volume inspect --format '{{index .Labels "com.docker.compose.project"}}' "${project}_postgres-data"
docker --context default network inspect --format '{{index .Labels "com.docker.compose.project"}}' "${project}_default"
```

同名リソースが別の作業コピーのものだったり、ボリュームだけが残っていて由来を確認できなかったりする場合は、起動を止める。元の作業場所、プロジェクト、ボリューム、設定を照合してから再開する。ランチャーの接続先の照合は、チェックアウトがそのリソースを所有していることの確認とは別に行う。

## DB の初期化

ランチャーは PostgreSQL の接続受付、認証、接続先と Compose コンテナの一致を確認する。`--auto` は空の DB で初期化の確認を表示し、既存 DB は Hibernate の `validate` で確認する。空か判定できない DB や初期化が中断した DB は停止する。手動の場合は空の DB に対して `./scripts/run-local.sh --init`、初期化済み DB に対しては引数なしで実行する。

初回の `update` では、専用の空スキーマを印として記録し、シードのコミット時に解除する。処理中は DB 単位のロックを保持する。既存 DB では利用者が削除したユーザーや業務データを再登録しない。印の導入前に発生した初期化失敗は自動判定できない。ローカル開発用ユーザーの登録は合成データの設定から独立している。

### ホスト側でアプリを起動する

所有元と設定を確認した後、`postgres` を起動する。`compose ps` で状態が `healthy` になるまで待つ。

```bash
docker --context default compose up -d postgres
docker --context default compose ps
```

**新しい空の DB の場合だけ** 次を実行し、初期化の確認に同意する場合は `y` を入力する。

```bash
./scripts/run-local.sh --init
```

**初期化済みの DB** では通常起動を使う。

```bash
./scripts/run-local.sh
```

`Application ready:` の後に表示された URL を開く。IDE から直接起動する場合も、空 DB の初期化チェックや中断時の保護を迂回しないこと。このガイドの検証対象はランチャーによる起動。

### 停止・テスト・ビルド

アプリの起動端末で `Ctrl+C` を押し、終了後に DB を停止する。ボリュームは保持する。

```bash
docker --context default compose stop postgres
```

```bash
bash scripts/tests/local/run-local.test.sh
bash scripts/check-shell.sh
./mvnw verify
```

ShellCheck が未導入の場合は Ubuntu の `shellcheck` パッケージを導入してから実行する。

## 5. よくあるエラー

| 症状                                              | 確認・対処                                                                                                                                                                           |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `.env` がない、必須値が空、書式が不正             | `.env.example` と照合し、値は端末や共有ログに表示せずエディターで修正する                                                                                                            |
| PostgreSQL が見つからない、接続受付待ちで終了する | Docker Desktop の WSL 統合、既定のローカル Docker コンテキスト、`docker --context default compose ps` の状態を確認する                                                               |
| PostgreSQL のポートが競合する、接続先が拒否される | `.env` の `LOCAL_DB_PORT` を確認する。既定は `5433`。競合時は未使用ポートに変更し、同じプロジェクトで Compose を起動し直す。転送先や別管理の DB を使わない                           |
| DB 認証に失敗する                                 | 既存ボリュームのパスワードと `.env` が一致することを確認する。Compose の環境変数の変更だけでは既存 DB のパスワードは更新されない。データを削除せず、既存の認証情報を管理者に確認する |
| 通常起動でスキーマの不足を検出する                | 新規の空 DB なら `--init` を実行する。初期化中断後や既存 DB の不整合は DB の状態を確認してから復旧する                                                                               |
| `Local database initialization was interrupted.`  | 下記の「初期化が中断された場合」に従う                                                                                                                                               |
| ブラウザで接続できない                            | 以下の手順で、WSL 内の待ち受けと Windows 側からの HTTP 応答を確認する                                                                                                                |
| 同じチェックアウトからの起動が拒否される          | 先に起動した処理の状態を確認し、起動端末から通常の手順で停止する                                                                                                                     |

### 5.1. PostgreSQL のポート競合

検証環境では Windows 上の既存 PostgreSQL プロセスが既定の `5433` を使用していた。`.env` で `LOCAL_DB_PORT=5434` に変更すると起動できた。`5434` は代替ポートの一例なので、環境に応じて空いているポートを選ぶ。

### 5.2. Windows から WSL のアプリケーションに接続できない

最初の確認では WSL 内の HTTP リクエストに応答したが、Windows からは接続できず、Java の待ち受けは IPv4 マップ IPv6 アドレスとして表示された。JVM オプション `-Djava.net.preferIPv4Stack=true` の追加後、待ち受けは `127.0.0.1` と表示され、WSL と Windows の両方で HTTP 応答を確認できた。その後、Windows ブラウザでもアクセスを確認した。WSL のネットワーク機構に起因するかは未確認。

WSL で待ち受けと HTTP 応答を確認する。

```bash
ss -ltnp | grep ':8080'
curl -I http://127.0.0.1:8080/login
```

Windows の PowerShell で HTTP 応答を確認する。

```powershell
curl.exe -I http://localhost:8080/login
```

`LOCAL_HTTP_PORT` を変更した場合は、待ち受けの検索と URL の両方で `8080` を設定値に置き換える。

### 5.3. 同じチェックアウトからの二重起動

```text
Error: Another local launcher is running for this checkout.
```

先に起動した端末で、ビルド中、初期化の確認待ち、または Spring Boot の実行中かを確認する。起動端末が分からない場合は、WSL 側の `ss` で対象ポートを待ち受ける Java プロセスの PID を調べ、`readlink /proc/<PID>/cwd` の `<PID>` をその番号に置き換えて作業ディレクトリを確認する。同じチェックアウトの処理を再起動する場合は、元の端末で `Ctrl+C` を押し、終了を確認してから通常起動する。

### 5.4. 初期化が中断された場合

エラー出力から失敗原因を確認し、元の DB とボリュームを保全する。保持が必要なデータがある場合はバックアップを取り、DB の状態を確認できる管理者に復旧を依頼する。起動を再開するためだけに印を手動で削除すると、必要な初期データがない状態で起動するおそれがある。

セットアップをやり直す場合は、元のボリュームを残したまま、別のディレクトリ名で作業コピーを用意する。そのコピーで初回セットアップを実施し、既存プロジェクトと異なる Compose プロジェクトおよび未使用のポートを使って、新しい空の DB を初期化する。全体 Compose の場合は [全体 Compose の初回セットアップ](full-compose.md#初回セットアップ) に従う。

## 6. 動作確認記録

### 6.1. 自動・統合検証（2026-12-05 JST）

2026-12-05 JST に、WSL 2 の Ubuntu 24.04.4 LTS、Java 21.0.13.1、Docker Engine 29.2.0、Compose 5.0.2、PostgreSQL クライアント 16.15 で確認した。既存の `.env` とボリュームから分離した作業コピーで、空きポートを指定し PostgreSQL 17.11 を起動した。

- 初回初期化後に、HTTP のフォームログインで ADMIN と INSPECTOR のダッシュボード、設備登録、点検登録、履歴と詳細を確認した。INSPECTOR による設備登録画面へのアクセスは HTTP 403 だった。
- `Ctrl+C` によるアプリ停止、Compose を使用した DB の停止・再起動、通常起動後の設備・点検データの保持を確認した。試験用 DB で除いた開発用 ADMIN は通常起動後も再登録されなかった。
- 必須設定の不足、PostgreSQL 停止、DB 認証失敗、既存 DB への初期化を検出し、各ケースで起動前に終了コード 1 を返した。
- 改訂版では、ローカルと通常構成の両方で、未指定・`true`・`false`・無効値を PostgreSQL 17.11 で確認した。ローカルの `false` では開発用ユーザーのみ登録され、通常構成の `true` では合成業務データのみ登録された。
- 既存DBでの設定変更と再起動で削除済みの行が復活しないこと、部分初期化済みのDBを変更せず起動を拒否すること、同時起動時に一方のみ初回処理を実行することを確認した。
- この時点ではブラウザでの手動表示、他 OS、AWS 実環境での動作は未確認だった。

### 6.2. Windows ブラウザでの手動確認（2026-12-08 JST）

| 確認項目                                                                             | 結果 |
| ------------------------------------------------------------------------------------ | ---- |
| Windows ブラウザからのアクセス                                                       | PASS |
| ADMIN のログイン、ダッシュボード、設備検索・登録・詳細表示、点検履歴・詳細表示       | PASS |
| INSPECTOR のログイン、ダッシュボード、点検登録、点検履歴・詳細表示                   | PASS |
| ロールごとの UI 表示、INSPECTOR による `/equipment/new` へのアクセス拒否（HTTP 403） | PASS |
| ログアウト後にログイン画面へ戻ること                                                 | PASS |
| 再起動後の設備・点検履歴・点検結果の保持、確認データ内での設備・点検履歴の重複なし   | PASS |

再起動後に既存設備 `EQ-001`、新規設備 `EQ-TEST-001`、既存の点検履歴と新規点検（ID `2`）を確認した。新規点検にはモーター温度 `25.0000°C`、油漏れなし、両項目の正常判定、コメント「ローカル環境・永続化確認テスト」が保持されていた。

### 6.3. 起動スクリプトの回帰テスト（2026-12-08 JST）

```bash
bash -n scripts/tests/local/run-local.test.sh
bash scripts/tests/local/run-local.test.sh
bash scripts/tests/local/run-local.test.sh </dev/null
git diff --check
```

全コマンドが成功し、テストの 2 回の実行はいずれも `PASS: 21 local launcher cases` を返した。非対話の初期化拒否テストでは標準入力を明示的に `/dev/null` に設定した。Java のスタブでは `-Djava.net.preferIPv4Stack=true` が `-jar` より前に渡ることを確認した。実際の待ち受け、WSL と Windows からの HTTP 応答、Windows ブラウザでのアクセスは手動で確認した。

### 6.4. レビュー指摘の修正と最終検証（2026-12-08 JST）

リポジトリレビューで検出された R-001、R-002 を修正した。

- ローカル DB の初期化中断を検出し、通常起動および再初期化を拒否する処理を追加した。
- 通常構成における Hibernate のスキーマ管理設定の強制上書きを削除した。
- 隔離した PostgreSQL 17.11 で、初期化の成功・失敗、既存データの保持、削除済みデータの再登録防止、スキーマ管理設定の動作を確認した。

| 検証項目                     | 結果                                          |
| ---------------------------- | --------------------------------------------- |
| Maven verify                 | PASS（240件成功、失敗・エラー・スキップなし） |
| Checkstyle                   | PASS（違反0件）                               |
| 起動スクリプトの構文チェック | PASS                                          |
| 起動スクリプトの回帰テスト   | PASS（23件）                                  |
| 非対話環境での回帰テスト     | PASS（23件）                                  |
| git diff --check dev         | PASS                                          |

### 6.5. 検証範囲

手動確認の対象は上記の Windows と WSL 2 の構成および記載した操作。その他の OS、AWS 実環境、セキュリティ・認可の包括的な検証、全機能の網羅的な確認は対象外。

### 6.6. 旧セットアップ自動化の検証（2026-12-10 JST）

以下は廃止したセットアップ自動化を使った当時の記録。現行の操作手順は上記のランチャーによる起動を参照。

- 構築済み環境で、別の作業コピーと専用 Compose プロジェクトを使用した。拒否時に `.env` が作られないこと、承認後の設定生成と初回初期化、Windows と WSL の `/login` の HTTP 200、ADMIN と INSPECTOR のログイン、設備登録と詳細、点検登録・履歴・詳細、および INSPECTOR の設備登録画面への HTTP 403 を確認した。
- アプリの割り込み停止、DB 停止後の再起動、設定・設備・点検データの保持、削除した開発用ユーザーの再登録防止を確認した。隔離 DB に初期化中断の印を置くと起動を拒否し、検証用の印を除いた後は既存データを保持して再起動できた。
- Windows PowerShell 5.1 で構文を確認した。モックでは WSL と Ubuntu の導入分岐、承認・拒否、ネイティブ終了コード、再起動案内、Docker Desktop の導入と再利用の分岐を確認した。Ubuntu 側のモックでは依存関係の承認、拒否、失敗、導入済みのスキップ、ポート競合、Docker 所有元の不一致などを確認した。
- 開発ツール未導入の Windows での WSL・Ubuntu・Docker Desktop の実インストール、ダウンロードした PowerShell スクリプトからの実クローン、再起動後の一連の再開は未検証。既存開発環境のソフトウェアの削除や入れ直しは行っていない。

### 6.7. 手動の DB 専用手順の確認（2026-12-12 JST）

- 隔離した作業コピーで、Compose コンテナの作業ディレクトリと設定ファイルのラベル、DB のマウント先、ボリュームとネットワークのプロジェクトラベルを照合した。`postgres` が `healthy` になった後、`./scripts/run-local.sh --init` と通常起動でログイン URL の HTTP 200 を確認した。設備データは保持され、削除した検証用の開発ユーザーは通常起動で再登録されなかった。
- ランチャー回帰テストは30件、Maven `verify` は240件が成功し、Checkstyle は違反0件だった。ランチャー、共通ヘルパー、その回帰テストを対象にした ShellCheck も通過した。
- `bash scripts/check-shell.sh` は、この変更の対象外である既存の PR 補助スクリプトで ShellCheck 0.9.0 の `SC2119` を2件検出し、終了コード `1` だった。
