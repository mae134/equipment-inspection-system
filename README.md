# 設備点検管理システム

設備情報、点検項目、点検結果、点検履歴を管理する Web アプリケーションです。

## Windows で試す

1. Windows 11 が公式の動作要件を満たしていることを確認し、Docker Desktop をインストールして起動します。インストール方法や初回設定によっては管理者権限が必要です。Docker Desktop は組織や利用目的によって有料契約が必要です。職場などの管理されたパソコンでは、導入の可否と契約を管理者に確認してください。 [Windows 版の導入手順と権限](https://docs.docker.com/desktop/setup/install/windows-install/)・[Docker Desktop の利用条件](https://docs.docker.com/subscription-billing/desktop-license/)

   Docker Desktop は Linux コンテナーモードで使用します。Docker Engine 28 以降と対応する Docker Compose が必要です。 [対応条件](docs/development/full-compose-technical-guide.md#実行環境)
2. GitHub の **Code → Download ZIP** から ZIP をダウンロードし、すべて展開します。
3. 展開先の `windows` フォルダーを開きます。
4. `setup-local-environment.bat` をダブルクリックし、完了を待ちます。

   > **注意**
   >
   > Windows のセキュリティ警告が表示される場合があります。
   > 本リポジトリから取得したファイルであることを確認し、
   > 信頼できる場合は「実行」を選択してください。

5. `start-local-environment.bat` をダブルクリックします。準備ができるとログイン画面が開きます。
6. [ログインと動作確認](docs/development/local-setup.md) に記載されているテストアカウントでログインします。

### 停止・再起動・削除

展開先の `windows` フォルダーから、以下の操作を行えます。

| 操作   | ダブルクリックするファイル     |
| ------ | ------------------------------ |
| 停止   | `stop-local-environment.bat`   |
| 再起動 | `start-local-environment.bat`  |
| 削除   | `remove-local-environment.bat` |

停止しても登録データは保持されます。
削除を確認すると、このフォルダー専用の環境とその登録データが削除されます。

- [ログインと動作確認](docs/development/local-setup.md)
- [Windows・Linux/WSL ランチャーと手動操作](docs/development/full-compose.md)
- [開発ガイド](docs/development/development-guide.md)
- [DB 専用 Docker Compose での開発](docs/development/docker-compose.md)
