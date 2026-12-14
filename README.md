# 設備点検管理システム

設備情報、点検項目、点検結果、点検履歴を管理する Web アプリケーションです。

## Windows で試す

1. [Docker Desktop](https://www.docker.com/products/docker-desktop/) をインストールして起動します。
2. GitHub の **Code → Download ZIP** から ZIP をダウンロードし、すべて展開します。
3. 展開先の `windows` フォルダーを開きます。
4. `setup-local-environment.bat` をダブルクリックし、完了を待ちます。
5. `start-local-environment.bat` をダブルクリックします。準備ができるとログイン画面が開きます。

次回は同じフォルダーで起動ファイルをダブルクリックします。停止は `stop-local-environment.bat`、削除は `remove-local-environment.bat` です。削除を確認すると、このフォルダー専用の環境とその登録データが削除されます。

- [ログインと動作確認](docs/development/local-setup.md)
- [Windows・Linux/WSL ランチャーと手動操作](docs/development/full-compose.md)
- [開発ガイド](docs/development/development-guide.md)
- [DB 専用 Docker Compose での開発](docs/development/docker-compose.md)
