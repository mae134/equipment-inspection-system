# アプリのセットアップと起動

開発用のアプリを手元のパソコンで準備し、ブラウザで使う手順です。

## Windows で使う

[README の「Windows で試す」](../../README.md#windows-で試す) に沿って、Docker Desktop の導入条件を確認してから進めてください。起動時に対応バージョンや接続先のエラーが出た場合は、[実行環境の条件](full-compose-technical-guide.md#実行環境) を確認してください。

## Linux・WSL で使う

1. **必要なソフトを準備します。** Bash で操作します。Git、`curl`、`flock`、`sha256sum` が必要です。初回のセットアップにはインターネット接続が必要です。

   Ubuntu（WSL を含む）では、以下のコマンドで必要なソフトをインストールできます。

   ```bash
      sudo apt update
      sudo apt install -y git curl util-linux coreutils
   ```

   - **Linux** — Docker Engine 28.0.0 以降と Docker Compose をインストールし、Docker を起動します。普段使うユーザーで Docker を実行できるようにしてください。 [Docker Engine のインストール](https://docs.docker.com/engine/install/)・[Docker Compose のインストール](https://docs.docker.com/compose/install/linux/)
   - **WSL** — Windows で Docker Desktop を起動し、Linux コンテナーモードにします。設定画面の **Resources → WSL Integration** で使用する WSL 2 の Linux（Ubuntu など）を有効にし、その Linux の端末を開きます。 [Docker Desktop の WSL 2 設定](https://docs.docker.com/desktop/features/wsl/)

   操作する端末で、Docker に接続して種類とバージョンを表示し、続けて Docker Compose のバージョンを表示します。1 行目が `linux` と 28 以上のバージョン番号を表示し、2 行目も成功したら次へ進みます。

   ```bash
   docker --host unix:///var/run/docker.sock info --format '{{.OSType}} {{.ServerVersion}}'
   docker compose version
   ```

2. **リポジトリを取得します。** アプリのファイルを保存したいフォルダーに移動します。
   例えば、ホームディレクトリに取得する場合は、次のコマンドを実行します。

   ```bash
   cd ~
   ```

   続いて、リポジトリを取得します。

   ```bash
   git clone https://github.com/mae134/equipment-inspection-system.git
   ```

   この手順書を GitHub の別ブランチやタグで開いている場合は、
   URL の前に `--branch 名前` を加え、`名前` をそのブランチ名やタグ名に置き換えてください。

3. **リポジトリのフォルダーを開きます。** 次のコマンドで取得したフォルダーに移動します。以降のコマンドもこのフォルダーで実行します。

   ```bash
   cd equipment-inspection-system
   ```

4. **初回セットアップを行います。** 次のコマンドでアプリと初回データを準備します。数分かかる場合があります。「セットアップが完了しました」と表示されるまで待ちます。

   ```bash
   ./linux/setup-local-environment.sh
   ```

5. **アプリを起動します。** 次のコマンドを実行し、ログイン画面の URL が表示されるまで待ちます。

   ```bash
   ./linux/start-local-environment.sh
   ```

6. **ログイン画面を開きます。** 端末に表示された URL をブラウザで開きます。
7. **テストアカウントでログインします。** [ログインして試す](local-setup.md#ログインして試す) に記載のメールアドレスとパスワードを使います。

## 停止・再起動・削除

セットアップしたフォルダーで、必要な操作を選んで実行します。

| 操作   | コマンド                              |
| ------ | ------------------------------------- |
| 停止   | `./linux/stop-local-environment.sh`   |
| 再起動 | `./linux/start-local-environment.sh`  |
| 削除   | `./linux/remove-local-environment.sh` |

停止しても登録データは残り、次回の起動時に使えます。端末で削除を確認されたときに `y` を入力すると、このフォルダー専用の環境と登録データが完全に削除されます。削除したデータは元に戻せません。

## うまくいかないとき

- **Docker に接続できない** — Docker が起動しているか確認します。WSL では、使っている Linux の WSL Integration が有効か確認します。Docker や Compose の対応バージョンに関するエラーは、[実行環境の条件](full-compose-technical-guide.md#実行環境) を確認してください。
- **アプリの準備に失敗した** — インターネット接続を確認し、端末に表示された案内に従ってください。
- **起動時にセットアップを求められる** — セットアップしたフォルダーで実行しているか、セットアップが完了しているか確認します。
- **ログイン画面が開かない** — 起動が完了してから、最後に表示された URL を開きます。起動時に URL が変わる場合があります。
- **初回データの準備に失敗した、設定が見つからない** — 登録データを守るため、環境の削除はせず、表示されたメッセージを開発担当者に伝えてください。

[ランチャーの復旧と手動操作の技術ガイド](full-compose-technical-guide.md) と [過去の検証記録](../verification/full-compose-verification.md) も参照できます。
