# 全体 Docker Compose の技術ガイド

起動手順は [アプリのセットアップと起動](full-compose.md) を参照してください。

## 実行環境

- Windows ランチャーは Windows PowerShell と Windows の Docker CLI を使います。Docker Desktop の WSL 2 バックエンドを利用する場合も、個別の Linux ディストリビューションは不要です。
- Linux・WSL ランチャーは Linux 側の作業コピーで Bash と Docker CLI を使います。`flock` と `sha256sum` を使い、起動時は `curl` でログイン URL が HTTP 200 を返すまで待ちます。
- Docker Desktop は Linux コンテナーモードで起動します。WSL では `Settings → Resources → WSL Integration` で使用するディストリビューションを有効にします。 [Docker Desktop の WSL 2 バックエンド](https://docs.docker.com/desktop/features/wsl/)
- Windows・Linux・WSL 共通で、`start --wait-timeout` に対応した Docker Compose が必要です。アプリの公開範囲をループバックに限定するため、Docker Engine 28.0.0 以降を使用します。 [Docker のポート公開仕様](https://docs.docker.com/engine/network/port-publishing/)
- ホスト側に Java、Maven、PostgreSQL クライアントを導入する必要はありません。初回はイメージと Maven の依存関係の取得にインターネット接続が必要です。

## ランチャーの構成と復旧

- ランチャーは `compose.full.yaml` に `scripts/launcher/compose.launcher.yaml` を重ねます。ランチャーの実行中は `DOCKER_HOST`、`DOCKER_CONTEXT`、`DOCKER_CONFIG` などの接続設定を引き継ぎません。Docker の既定の接続先を確認し、Windows では `npipe:////./pipe/docker_engine`、Linux・WSL では `unix:///var/run/docker.sock` を各 Docker 操作に明示します。接続先のエラーが出た場合は、Docker Desktop またはローカル Docker Engine の設定と、WSL では対象の Linux との連携を確認してください。
- セットアップは専用の PostgreSQL とアプリイメージを用意し、既存の空 DB チェックと中断マーカーを使用して初期化します。アプリのコンテナは起動せずに作成します。起動はセットアップ完了後に行い、通常は既存のコンテナとイメージを使います。

### 所有者と設定ファイル

- 作業コピーの絶対パスと実行プラットフォームから所有者を識別し、ランダムな Compose プロジェクト名、ポート、DB パスワード、進行状態を `.env.launcher.<所有者ID>` に保存します。手動環境の `.env.full` は従来どおり利用できます。設定ファイルには資格情報が含まれるため、共有しないでください。
- Windows と WSL の作業コピーは同じ Docker Engine を共有できます。フォルダーをコピー・移動すると、移動先の操作は新しい環境として扱われます。元の作業コピーの環境を使うには元のパスに戻してください。ランチャーは手動環境を引き継ぎません。

### ポートが使用中の場合

- アプリは `127.0.0.1` からのみアクセスできます。ポートが起動時に使われている場合は、空きポートを選び直します。このときアプリのコンテナだけを作り直し、DB コンテナとボリュームを保持します。表示された URL を使用してください。

### 削除時の保護

- 削除は所有者ラベル、プロジェクト名、ネットワークとボリュームの利用状況を確認し、入力で確認を求めます。別のタグやコンテナから参照されているアプリイメージは保持します。削除を途中で中断した場合は、元のフォルダーで削除を再実行できます。確認して削除を進めると、対象の DB ボリュームと登録データは元に戻せません。設定と進行状態は削除完了まで残ります。

### エラーの確認と復旧

- 問題が続く場合は、`.env.launcher.<所有者ID>.log` の操作名・失敗箇所と表示されたメッセージを確認します。セットアップが中断マーカーで拒否された場合は、DB を保持して [復旧時の注意](docker-compose.md#54-初期化が中断された場合) を参照してください。設定が失われた場合や所有者が一致しない場合は、対象を削除せず、元のフォルダーと設定を確認してください。

## 手動での Docker Compose 操作

既存の手動環境は次の手順を引き続き利用できます。DB だけを起動する場合は [DB 専用の開発環境](docker-compose.md) を参照してください。

### 初回セットアップ

1. **Windows PowerShell または Linux・WSL の Bash** でリポジトリのルートを開き、設定ファイルを編集します。すでに初期化した DB を使う場合は、作成時のパスワードを維持してください。PowerShell では次のコマンドを使えます。Linux・WSL では任意のテキストエディターで同じファイルを開きます。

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

   **Linux・WSL（Bash）**

   ```bash
   compose=(-p equipment-inspection-full --env-file .env.full -f compose.full.yaml)
   ```

3. **新しい空の DB の場合だけ**、初期化を実行します。DB が接続を受け付けるまで待ち、アプリケーションのビルド、開発用アカウントと合成データの登録を行います。初期化用コンテナは完了後に終了します。

   **PowerShell と WSL が同じ Docker Engine と初期化済み Compose プロジェクトを使う場合、端末を切り替えても初期化は不要です。** 同じプロジェクト名、Compose ファイル、`.env.full` の設定を使い、手順4へ進みます。

   **Windows PowerShell**

   ```powershell
   docker compose @compose run --rm --build app --spring.main.web-application-type=none --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true
   ```

   **Linux・WSL（Bash）**

   ```bash
   docker compose "${compose[@]}" run --rm --build app --spring.main.web-application-type=none --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true
   ```

4. 初期化が終了コード `0` で完了したら、アプリを起動します。初期化済みの DB では、このコマンドから始めます。

   **Windows PowerShell**

   ```powershell
   docker compose @compose up -d
   ```

   **Linux・WSL（Bash）**

   ```bash
   docker compose "${compose[@]}" up -d
   ```

5. ブラウザで [ログイン画面](http://127.0.0.1:8081/login) を開きます。`FULL_APP_PORT` を指定した場合は、そのポートを使います。起動直後に開けない場合は、下のログ確認コマンドでアプリの起動を確認します。

| ロール | メールアドレス | パスワード |
| --- | --- | --- |
| ADMIN | `admin@example.com` | `password` |
| INSPECTOR | `inspector@example.com` | `password` |

初回に作成されるローカル専用アカウントです。既存 DB では登録済みアカウントを使います。

### 停止・再起動・再ビルド

共通引数を設定した端末で実行します。

| 操作 | Windows PowerShell | Linux・WSL（Bash） |
| --- | --- | --- |
| 状態の確認 | `docker compose @compose ps` | `docker compose "${compose[@]}" ps` |
| アプリのログ確認 | `docker compose @compose logs --tail 100 app` | `docker compose "${compose[@]}" logs --tail 100 app` |
| 停止 | `docker compose @compose stop` | `docker compose "${compose[@]}" stop` |
| 停止後に再起動 | `docker compose @compose up -d` | `docker compose "${compose[@]}" up -d` |
| ソースの変更を再ビルドして起動 | `docker compose @compose up -d --build` | `docker compose "${compose[@]}" up -d --build` |
| DB ボリュームを残してコンテナとネットワークを撤去 | `docker compose @compose down` | `docker compose "${compose[@]}" down` |

DB データはプロジェクト専用の名前付きボリュームに保存されます。データを保持する運用では、`down -v` や手動のボリューム削除を実行しないでください。

### 設定と問題が起きたとき

- **ポート競合** — `.env.full` の `FULL_APP_PORT` を空いているポートに変更し、手順4の起動コマンドを実行します。アプリは `127.0.0.1` にだけ公開されます。PostgreSQL への接続は Compose ネットワーク内で行われます。
- **DB の認証エラー** — 初回に設定した `FULL_DB_PASSWORD` を確認します。設定ファイルのパスワードを書き換えても、既存ボリュームの DB パスワードは変わりません。
- **初期化の中断** — 起動を中止し、元の DB ボリュームを保全します。既存 DB の状態とアプリケーションのログを確認します。既存 DB への初期化の再実行は拒否されます。空の環境でやり直す場合は、別のプロジェクト名とポートを選びます。 [復旧時の注意](docker-compose.md#54-初期化が中断された場合)
- **合成データ** — 初回は既定で有効です。不要な場合は初期化前に `.env.full` に `APP_SEED_DEMO_DATA=false` を追加します。開発用アカウントは作成されます。通常起動では既存データへの再投入は行われません。
- **プロジェクトの分離** — 全体構成の操作には上記の共通引数を使います。別の取得先で並行起動する場合は、異なるプロジェクト名と公開ポートを選びます。同名のコンテナやボリュームの所有元が分からない場合は操作を止めます。DB 専用の `compose.yaml` は引き続き利用できます。 [DB 専用環境の技術ガイド](docker-compose.md)
