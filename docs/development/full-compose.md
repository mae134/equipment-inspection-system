# Docker Compose でアプリケーションを起動する

開発者向けの標準手順です。Docker Desktop で Spring Boot と PostgreSQL をまとめて起動できます。初めて Windows でアプリを試す方は [セットアップと動作確認](local-setup.md) を参照してください。操作には Windows PowerShell または WSL（Ubuntu の Bash）を使います。PowerShell で操作する場合、個別の Ubuntu は不要です。どちらもホスト側に Java、Maven、PostgreSQL クライアントを導入する必要はありません。

Docker Desktop を Linux コンテナーモードで起動し、リポジトリを取得しておきます。初回はイメージと Maven の依存関係の取得にインターネット接続が必要です。ループバック公開のため、Docker Engine 28.0.0 以降を使います。 [Docker Desktop の WSL 2 バックエンド](https://docs.docker.com/desktop/features/wsl/)・[Docker のポート公開仕様](https://docs.docker.com/engine/network/port-publishing/)

WSL で操作する場合は、Docker Desktop の `Settings → Resources → WSL Integration` で使用する Ubuntu の登録名を有効にします。選んだ端末で `docker compose version` が実行できることを確認します。

## 初回セットアップ

1. **Windows PowerShell または WSL** でリポジトリのルートを開き、設定ファイルを編集します。すでに初期化した DB を使う場合は、作成時のパスワードを維持してください。PowerShell では次のコマンドを使えます。WSL では任意のテキストエディターで同じファイルを開きます。

   ```powershell
   notepad .env.full
   ```

   次の例を参考に、`FULL_DB_PASSWORD` にローカル DB 専用の十分に長いパスワードを設定します。英数字を使うと引用符なしで記入できます。新規保存時はファイル名が `.env.full` になっていることを確認してください。このファイルは Git と Docker ビルドコンテキストから除外されます。

   ```dotenv
   FULL_DB_PASSWORD=ReplaceWithYourOwnLocalPassword
   # FULL_APP_PORT=8081
   ```

2. 使用する端末で共通引数を設定します。新しい端末を開いたときにも設定します。既存の `.env` は [DB 専用環境](docker-compose.md) で使用するため、この手順では `.env.full` を使用します。

   **Windows PowerShell**

   ```powershell
   $compose = @('-p', 'equipment-inspection-full', '--env-file', '.env.full', '-f', 'compose.full.yaml')
   ```

   **WSL（Bash）**

   ```bash
   compose=(-p equipment-inspection-full --env-file .env.full -f compose.full.yaml)
   ```

3. **新しい空の DB の場合だけ**、初期化を実行します。DB が接続を受け付けるまで待ち、アプリケーションのビルド、開発用アカウントと合成データの登録を行います。初期化用コンテナは完了後に終了します。

   **PowerShell と WSL が同じ Docker Engine と初期化済み Compose プロジェクトを使う場合、端末を切り替えても初期化は不要です。** 同じプロジェクト名、Compose ファイル、`.env.full` の設定を使い、手順4へ進みます。

   **Windows PowerShell**

   ```powershell
   docker compose @compose run --rm --build app --spring.main.web-application-type=none --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true
   ```

   **WSL（Bash）**

   ```bash
   docker compose "${compose[@]}" run --rm --build app --spring.main.web-application-type=none --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true
   ```

4. 初期化が終了コード `0` で完了したら、アプリを起動します。初期化済みの DB では、このコマンドから始めます。

   **Windows PowerShell**

   ```powershell
   docker compose @compose up -d
   ```

   **WSL（Bash）**

   ```bash
   docker compose "${compose[@]}" up -d
   ```

5. Windows のブラウザで [ログイン画面](http://127.0.0.1:8081/login) を開きます。`FULL_APP_PORT` を指定した場合は、そのポートを使います。起動直後に開けない場合は、下のログ確認コマンドでアプリの起動を確認します。

| ロール | メールアドレス | パスワード |
| --- | --- | --- |
| ADMIN | `admin@example.com` | `password` |
| INSPECTOR | `inspector@example.com` | `password` |

初回に作成されるローカル専用アカウントです。既存 DB では登録済みアカウントを使います。

## 停止・再起動・再ビルド

共通引数を設定した端末で実行します。

| 操作 | Windows PowerShell | WSL（Bash） |
| --- | --- | --- |
| 状態の確認 | `docker compose @compose ps` | `docker compose "${compose[@]}" ps` |
| アプリのログ確認 | `docker compose @compose logs --tail 100 app` | `docker compose "${compose[@]}" logs --tail 100 app` |
| 停止 | `docker compose @compose stop` | `docker compose "${compose[@]}" stop` |
| 停止後に再起動 | `docker compose @compose up -d` | `docker compose "${compose[@]}" up -d` |
| ソースの変更を再ビルドして起動 | `docker compose @compose up -d --build` | `docker compose "${compose[@]}" up -d --build` |
| DB ボリュームを残してコンテナとネットワークを撤去 | `docker compose @compose down` | `docker compose "${compose[@]}" down` |

DB データはプロジェクト専用の名前付きボリュームに保存されます。データを保持する運用では、`down -v` や手動のボリューム削除を実行しないでください。

## 設定と問題が起きたとき

- **ポート競合** — `.env.full` の `FULL_APP_PORT` を空いているポートに変更し、手順4の起動コマンドを実行します。アプリは `127.0.0.1` にだけ公開されます。PostgreSQL への接続は Compose ネットワーク内で行われます。
- **DB の認証エラー** — 初回に設定した `FULL_DB_PASSWORD` を確認します。設定ファイルのパスワードを書き換えても、既存ボリュームの DB パスワードは変わりません。
- **初期化の中断** — ログを確認し、元の DB ボリュームを保全します。既存 DB への初期化の再実行は拒否されます。空の環境でやり直す場合は、別のプロジェクト名とポートを選びます。 [復旧時の注意](docker-compose.md#54-初期化が中断された場合)
- **合成データ** — 初回は既定で有効です。不要な場合は初期化前に `.env.full` に `APP_SEED_DEMO_DATA=false` を追加します。開発用アカウントは作成されます。通常起動では既存データへの再投入は行われません。
- **プロジェクトの分離** — 全体構成の操作には上記の共通引数を使います。別の取得先で並行起動する場合は、異なるプロジェクト名と公開ポートを選びます。同名のコンテナやボリュームの所有元が分からない場合は操作を止めます。DB 専用の `compose.yaml` は引き続き利用できます。 [DB 専用環境の技術ガイド](docker-compose.md)

## 動作確認

### Human による Windows PowerShell の受け入れ確認

- DB 初期化は終了コード `0` で完了し、Spring Boot と PostgreSQL が起動しました。
- ADMIN と INSPECTOR のログイン、合成データの表示、設備の登録と詳細表示、点検の登録と履歴表示を確認しました。
- コンテナの停止・再起動後も登録した設備が残りました。INSPECTOR で `/equipment/new` に直接アクセスすると HTTP 403 が返りました。

### 実装時の隔離環境での確認

2026-12-11 JST に、既存の開発 DB から分離した Compose プロジェクトで確認しました。

- Windows の一時ディレクトリに用意した作業コピーから、Java・Maven・`psql` を PATH に含めない Windows PowerShell で初回の2コマンドを実行し、ログイン URL が HTTP 200 を返すことを確認しました。
- 初期化コンテナは手動操作なしで終了コード `0` を返しました。開発用ユーザーと合成データが保存され、初期化中断マーカーは解除されました。
- 設定変更したホストポートは `127.0.0.1` に限定され、PostgreSQL のホスト公開はありませんでした。Windows Edge でログイン画面を表示しました。HTTP フォームで ADMIN と INSPECTOR のログイン、設備登録と閲覧、点検登録と履歴・詳細閲覧、INSPECTOR の設備登録画面へのアクセス拒否を確認しました。
- 停止・再起動・再ビルド後も登録データは保持されました。初期化の再実行、誤った認証情報、初期化中断マーカーがある状態での起動は拒否されました。
- 既存の `compose.yaml` を別の検証プロジェクトで同時に実行できました。Maven の既存テスト240件、Checkstyle、Spotless、既定の Dockerfile ターゲットのビルドも通過しました。

### WSL（Ubuntu/Bash）での隔離確認

2026-12-12 JST に、新しい Compose プロジェクトと専用ボリュームで、初回初期化の終了コード `0`、起動、状態・ログ表示、停止・再起動、再ビルド、ボリュームを残した `down` と再起動を確認しました。ログイン URL は HTTP 200 を返し、再起動後も開発用ユーザーと合成設備の件数は変わりませんでした。

### Issue #3 の最終手順の確認

2026-12-12 JST に、検証用ソース ZIP を Windows に展開し、専用プロジェクトで PowerShell の初期化、終了コード `0`、起動、Windows からのログイン URL の HTTP 200 を確認しました。HTTP フォームで両ロールのログイン、デモ設備の表示、設備の登録と詳細、点検の登録と履歴・詳細、INSPECTOR の権限外アクセスに対する HTTP 403 を確認しました。PowerShell で停止・再起動した後、同じプロジェクトを WSL で停止・再ビルド・起動し、初期化を繰り返さずに設備と点検データが保持されることを確認しました。

全体 Compose の設定、Dockerfile、初期化処理は Issue #180 の統合時から変えていません。認証失敗、再初期化、中断マーカーの拒否と既定 Dockerfile ターゲットの確認は、Issue #180 の検証結果を使用しています。

### 未検証

今回の検証ではローカルで作成したソース ZIP を使用しました。公開版の GitHub ZIP の取得、Windows エクスプローラーとメモ帳での一連の GUI 操作、個別の Ubuntu が未登録の Windows、新規 Windows への Docker Desktop 導入、AWS 実環境でのデプロイは未検証です。
