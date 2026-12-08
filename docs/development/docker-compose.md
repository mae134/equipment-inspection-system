# Docker Compose Development Environment

## 1. 対象環境

Windows の WSL 2 上の Ubuntu で、PostgreSQL 17 を Docker Compose で起動し、Spring Boot を WSL 上で実行する。起動時に AWS の設定や認証情報は必要ない。

| 必要なもの                           | 条件                                                                  |
| ------------------------------------ | --------------------------------------------------------------------- |
| Git、Bash、GNU coreutils、util-linux | Ubuntu 上で利用できること                                             |
| Java                                 | JDK 21                                                                |
| Maven                                | リポジトリに同梱された Maven Wrapper を使用                           |
| Docker Desktop と Docker Compose     | WSL 統合を有効にし、WSL からローカルの Docker Engine を利用できること |
| PostgreSQL クライアント              | `pg_isready` と `psql`（`PGREQUIREAUTH` 対応の 16 以上）              |

Docker Desktop を起動してから、WSL のターミナルで確認する。初回は Maven の依存関係と PostgreSQL イメージの取得にネットワーク接続が必要になる場合がある。

```bash
docker --context default info --format '{{.ServerVersion}}'
docker compose version
java -version
pg_isready --version
psql --version
```

## 2. 初回セットアップ

### 2.1. リポジトリの取得と設定

開発環境を構築する場合は `dev` ブランチを取得する。リリース版を使用する場合は、必要な変更が反映された `main` ブランチを取得する。

```bash
git clone --branch dev https://github.com/mae134/equipment-inspection-system.git
cd equipment-inspection-system
test -e .env || cp .env.example .env
chmod 600 .env
```

リポジトリ直下の信頼できる `.env` をエディターで開き、`DB_PASSWORD` に新規のローカル DB 用パスワードを設定する。既存ボリュームを使う場合は、ボリューム作成時のパスワードを設定する。`.env` は Git 管理対象外とし、認証情報をコマンド履歴、Git、共有ログに記録しない。

| 変数                 | 設定                                                              |
| -------------------- | ----------------------------------------------------------------- |
| `DB_PASSWORD`        | 必須。記入形式は `.env.example` を参照                            |
| `LOCAL_DB_PORT`      | 任意。既定値 `5433`                                               |
| `LOCAL_HTTP_PORT`    | 任意。既定値 `8080`                                               |
| `APP_SEED_DEMO_DATA` | 任意。省略時はローカルで `true`、通常構成（AWS を含む）で `false` |

DB 名は `equipment_inspection`、DB ユーザー名は `equipment_user`。起動スクリプトは上記のローカル用設定を読み込み、`.env` をシェルコードとして実行しない。AWS 用の `ALERT_EMAIL` や AWS 認証情報の設定は不要。Compose を実行するシェルで `DB_PASSWORD` や `LOCAL_DB_PORT` を別途 export している場合は、先に解除する。

### 2.2. PostgreSQL の起動と初期化

リポジトリルートで実行する。

```bash
docker --context default compose up -d postgres
docker --context default compose ps
./scripts/run-local.sh --init
```

`postgres` が `healthy` になり、既定では `127.0.0.1:5433` がコンテナの `5432` に割り当てられる。スクリプトは接続受付、Compose のローカル DB と接続先の一致、DB 認証を確認する。空の DB の初期化に同意する場合は `y` を入力する。既存のテーブルがある場合は初期化を拒否する。すでにセットアップ済みなら通常起動へ進む。

初回はスキーマを作成し、ローカル専用の開発用ユーザーを登録する。共通の合成設備・点検項目の登録は `APP_SEED_DEMO_DATA` で制御する。設定する場合は引用符なしの小文字 `true` または `false` を指定する。空欄や他の値では起動に失敗する。

ローカルで `false` にしてもスキーマと開発用ユーザーは作成される。通常構成（AWS を含む）で共通の合成業務データを入れる場合は、新規DBの初回起動時に環境変数を `true` にする。通常構成では開発用ユーザーを登録しない。AWS のアカウントは運用者が既存の登録手順で作成する。

初期化済みDBで値を変更しても、データの追加・削除・上書きは行われない。起動が途中で失敗してテーブルが残ったDBは `--init` で再利用できない。DBの状態を確認し、復旧方法を判断する。PostgreSQLでは起動時のスキーマ確認からシード完了までDB単位のロックを保持するため、同じDBへの起動が重なった場合は後続の起動が失敗することがある。

`--init` では、テーブル作成前に初期化中の印を専用の空スキーマに記録する。シードが成功したトランザクションで印を取り除く。処理が中断して印が残った場合は、通常起動と `--init` の両方が停止する。印を導入する前に失敗した DB の状態は自動判定できない。

### 2.3. ブラウザでの確認

起動後に Windows ブラウザで `http://localhost:8080/login` を開く。起動スクリプトは JVM に `-Djava.net.preferIPv4Stack=true` を渡し、アプリケーションの待ち受けを WSL 内の `127.0.0.1` に限定する。`LOCAL_HTTP_PORT` を変更した場合は URL にも反映する。

| ロール    | 開発用メールアドレス    | ローカル専用の固定サンプルパスワード |
| --------- | ----------------------- | ------------------------------------ |
| ADMIN     | `admin@example.com`     | `password`                           |
| INSPECTOR | `inspector@example.com` | `password`                           |

ダッシュボードを開き、ADMIN で設備を管理できること、INSPECTOR で点検を記録して履歴を表示できることを確認する。これらの共通公開サンプル値は外部公開環境のアカウントに使わない。

## 3. 通常起動・停止・再起動

PostgreSQL を先に起動し、その後に Spring Boot を起動する。

```bash
docker --context default compose up -d postgres
./scripts/run-local.sh
```

通常起動では `--init` は不要。既存のスキーマを検証して再利用し、初期ユーザーや合成データの再登録は行わない。同じチェックアウトから起動スクリプトを重ねて実行すると、後から実行した方がエラーで終了する。

停止時は、まず起動端末で `Ctrl+C` を押して Spring Boot を停止する。終了を確認してから、次のコマンドで PostgreSQL を停止する。

```bash
docker --context default compose stop postgres
```

再起動は通常起動と同じ手順を使う。ボリュームにデータが残る。既存環境では同じリポジトリのパスと Compose プロジェクトを使う。ポート設定の変更でコンテナが再作成されても、同じプロジェクトのボリュームは保持される。通常運用でボリュームを削除しない。

## 4. テストとビルド

```bash
bash scripts/tests/local/run-local.test.sh
./mvnw test
./mvnw verify
./mvnw package
```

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

セットアップをやり直す場合は、元のボリュームを残したまま、別のディレクトリ名で作業コピーを用意する。そのコピーで「初回セットアップ」を実施し、既存プロジェクトと異なる Compose プロジェクトおよび未使用のポートを使って、新しい空の DB を初期化する。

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
