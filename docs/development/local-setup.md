# Windows で設備点検管理システムを試す

Windows 11 の PowerShell から、Docker Compose を使用してアプリケーションを起動する手順です。

必要なソフトウェアは Docker Desktop です。Git、Java、Maven、PostgreSQL クライアント、個別の Ubuntu の導入は不要です。

## 1. Docker Desktop を準備する

1. [Docker Desktop の公式サイト](https://www.docker.com/products/docker-desktop/)から Windows 用のインストーラーをダウンロードします。
2. インストーラーを実行し、WSL 2 を使用する設定でインストールします。
3. 必要に応じて Windows を再起動します。
4. スタートメニューから Docker Desktop を起動し、起動が完了するまで待ちます。
5. スタートメニューから **Windows PowerShell** を開き、次のコマンドを実行します。

```powershell
docker version --format '{{.Server.Version}}'
docker compose version
```

Docker Engine が **28.0.0 以上**であり、Docker Compose のバージョンが表示されることを確認してください。

導入条件や設定の詳細は [Docker Desktop に関する補足](#docker-desktop-に関する補足)を参照してください。

## 2. ソースコードをダウンロードする

1. [GitHub リポジトリ](https://github.com/mae134/equipment-inspection-system)を開き、案内されたブランチまたはタグを選択します。
2. **Code → Download ZIP** を選択します。
3. ダウンロードした ZIP ファイルを右クリックし、「すべて展開」を選択します。
4. 展開したフォルダーの中から `compose.full.yaml` があるフォルダーを開きます。
5. エクスプローラーのアドレスバーからフォルダーのパスをコピーします。

PowerShell で次のコマンドを実行します。引用符の中は、コピーしたパスに置き換えてください。

```powershell
Set-Location -LiteralPath 'ここに展開先のパスを貼り付ける'
Get-Item -LiteralPath .\compose.full.yaml
```

`compose.full.yaml` のファイル情報が表示されれば、準備完了です。

## 3. 設定ファイルを作成する

### 3.1 既存環境を確認する

次のコマンドを実行します。

```powershell
docker ps -a --filter 'label=com.docker.compose.project=equipment-inspection-full'
docker volume ls --filter 'name=^equipment-inspection-full_postgres-data$'
```

どちらも見出しだけが表示され、コンテナやボリュームが存在しなければ、次の手順に進みます。

既存のコンテナやボリュームが表示された場合は、[既存環境を利用する場合](#既存環境を利用する場合)を参照してください。コマンドがエラーになった場合は、原因を解消してから進んでください。

### 3.2 DB パスワードを設定する

次のコマンドを実行してメモ帳を開きます。

```powershell
notepad .env.full
```

ファイルの新規作成を確認された場合は、作成してください。

次の内容を入力します。

```dotenv
FULL_DB_PASSWORD=ReplaceWithYourOwnLocalPassword
```

`ReplaceWithYourOwnLocalPassword` を、自分で決めた十分に長い英数字のパスワードに置き換えて保存します。

- ファイル名：`.env.full`
- 保存先：`compose.full.yaml` と同じフォルダー

このパスワードは DB 専用です。アプリケーションへのログインには使用しません。

保存方法やパスワードの取り扱いについては、[設定ファイルに関する補足](#設定ファイルに関する補足)を参照してください。

### 3.3 起動用の共通引数を設定する

PowerShell で次のコマンドを実行します。

```powershell
$compose = @('-p', 'equipment-inspection-full', '--env-file', '.env.full', '-f', 'compose.full.yaml')
docker compose @compose ps -a
```

エラーが表示されなければ、次の手順に進みます。

## 4. アプリケーションを起動する

### 4.1 DB を初期化する（初回のみ）

**新しい空の DB を使用する場合のみ**、次のコマンドを実行します。

```powershell
docker compose @compose run --rm --build app --spring.main.web-application-type=none --spring.jpa.hibernate.ddl-auto=update --app.init.require-empty=true
$LASTEXITCODE
```

初回は必要なファイルのダウンロードとビルドが行われるため、時間がかかることがあります。

終了コードが `0` と表示されれば、初期化は完了です。

初期化に失敗した場合は、次の手順に進まず、[トラブルシューティング](#トラブルシューティング)を参照してください。

### 4.2 アプリケーションを起動する

```powershell
docker compose @compose up -d
```

続けて、起動状態を確認します。

```powershell
docker compose @compose ps
```

アプリケーションと DB が起動していることを確認します。

### 4.3 ブラウザでアクセスする

次のリンクを開きます。

**[設備点検管理システムを開く](http://127.0.0.1:8081/login)**

ログイン画面が表示されれば、起動完了です。

画面が表示されない場合は、少し待ってから再読み込みしてください。それでも表示されない場合は、[トラブルシューティング](#トラブルシューティング)を参照してください。

## 5. 主な機能を試す

### 5.1 ログインする

以下のローカル確認用アカウントを使用できます。

| ロール                  | メールアドレス          | パスワード |
| ----------------------- | ----------------------- | ---------- |
| ADMIN（設備管理者）     | `admin@example.com`     | `password` |
| INSPECTOR（点検担当者） | `inspector@example.com` | `password` |

### 5.2 設備を登録する

1. ADMIN でログインします。
2. ダッシュボードの「新規登録」を選択します。
3. 設備情報を入力します。

入力例：

| 項目       | 入力例     |
| ---------- | ---------- |
| 設備コード | DEMO-101   |
| 設備名     | テスト設備 |

その他の必須項目がある場合は、画面の案内に従って入力してください。

4. 設備を登録します。
5. 設備一覧から登録した設備の「詳細」を開きます。

### 5.3 点検結果を登録する

1. ログアウトします。
2. INSPECTOR でログインします。
3. 設備一覧からサンプル設備 `EQ-001` の「点検する」を選択します。
4. 点検日時を確認し、点検結果を入力します。

入力例：

| 項目         | 入力例 |
| ------------ | ------ |
| モーター温度 | 25     |
| 油漏れ       | なし   |

5. 点検結果を登録します。

### 5.4 点検履歴を確認する

1. 設備一覧から同じ設備の「点検履歴」を選択します。
2. 登録した点検結果の詳細を開きます。

ロールによる操作制限も確認する場合は、[アクセス権限の確認](#アクセス権限の確認)を参照してください。

## 6. アプリケーションを停止する

PowerShell で次のコマンドを実行します。

```powershell
docker compose @compose stop
```

アプリケーションと DB が停止します。

登録した設備や点検結果は、停止後も保持されます。

## 7. アプリケーションを再起動する

1. Docker Desktop を起動します。
2. PowerShell を開きます。
3. [手順2](#2-ソースコードをダウンロードする)と同じフォルダーに移動します。
4. [手順3.3](#33-起動用の共通引数を設定する)の共通引数を設定します。

次のコマンドを実行します。

```powershell
docker compose @compose up -d
```

[ログイン画面](http://127.0.0.1:8081/login)を開きます。

設定ファイルの再作成や DB の再初期化は不要です。

---

## 補足

### Docker Desktop に関する補足

Docker Desktop の導入には、Windows のシステム要件、仮想化、WSL 2 の要件を満たしている必要があります。

- WSL の有効化や更新には、管理者権限や Windows の再起動が必要になる場合があります。
- Docker Desktop は WSL 2 バックエンドおよび Linux コンテナーモードで使用してください。
- 組織の端末で使用する場合は、ソフトウェアの導入権限と Docker Desktop の利用条件を確認してください。
- Docker Engine 28.0.0 以上を使用することで、ループバックへのポート公開に関する既知の旧バージョンの問題を回避します。

公式ドキュメント：

- [Docker Desktop for Windows](https://docs.docker.com/desktop/setup/install/windows-install/)
- [Docker Desktop の WSL 2 設定](https://docs.docker.com/desktop/features/wsl/)
- [ポート公開に関する仕様](https://docs.docker.com/engine/network/port-publishing/)

### ソースコードの取得に関する補足

コミットを指定された場合は、そのコミットのファイル一覧から ZIP をダウンロードしてください。

取得対象に `compose.full.yaml` と本ガイドが含まれていることを確認してください。

詳細は [GitHub の ZIP ダウンロード手順](https://docs.github.com/ja/repositories/working-with-files/using-files/downloading-source-code-archives)を参照してください。

### 設定ファイルに関する補足

`.env.full` はローカル環境専用の設定ファイルです。

- ファイル名に `.txt` が付かないようにしてください。
- メモ帳で名前を付けて保存する場合は、ファイルの種類を「すべてのファイル」にしてください。
- パスワードには十分に長い英数字を使用してください。
- ファイルの共有や公開は行わないでください。
- 既存 DB のパスワードを変更する目的で、このファイルを書き換えないでください。

### 既存環境を利用する場合

既存のコンテナやボリュームが存在する場合は、以下を確認してください。

- 自分が作成した環境であること。
- 元の作業フォルダーが分かること。
- DB 作成時の `.env.full` が残っていること。

すべて確認できた場合は、元のフォルダーと設定ファイルを使用してください。

初期化済みの環境では、DB の再初期化は行わず、通常の起動手順を使用してください。

所有元や設定が分からない場合は、操作を中止してください。既存のコンテナやボリュームを削除しないでください。

別の作業コピーを並行して使用する場合は、[開発者向けガイド](full-compose.md#設定と問題が起きたとき)を参照してください。

### アクセス権限の確認

本システムでは、ロールによって利用できる機能が制限されています。

INSPECTOR でログインした状態で、次の URL を開いてください。

[設備登録画面](http://127.0.0.1:8081/equipment/new)

アクセスが拒否されることを確認します。

公開ポートを変更した場合は、URL のポート番号も変更してください。

なお、手順5の確認用アカウントは新規 DB のローカル環境専用です。既存 DB では登録済みのアカウントを使用してください。

## トラブルシューティング

### Docker に接続できない

Docker Desktop が起動していること、および Linux コンテナーモードになっていることを確認してください。

インストールや利用が制限されている場合は、端末の管理者に確認してください。

### 設定ファイルが見つからない

PowerShell で次のコマンドを実行します。

```powershell
Get-Item -LiteralPath .\.env.full
```

ファイルが見つからない場合は、保存先とファイル名を確認してください。

### ログイン画面が表示されない

起動状態とアプリケーションのログを確認します。

```powershell
docker compose @compose ps -a
docker compose @compose logs --tail 100 app
```

アプリケーションの起動が完了していない場合は、少し待ってからブラウザを再読み込みしてください。

### ポートが使用されている

`.env.full` に、使用されていないポート番号を追加します。

```dotenv
FULL_APP_PORT=8082
```

起動コマンドを再実行します。

```powershell
docker compose @compose up -d
```

ブラウザでアクセスする URL も変更します。

http://127.0.0.1:8082/login

### DB の初期化や接続に失敗した

`.env.full` のファイル名とパスワードを確認してください。

既存の DB を使用する場合は、作成時のパスワードが必要です。

原因が分かるまでは初期化を繰り返さず、既存のボリュームを保持してください。

詳細は [開発者向けガイドの復旧手順](full-compose.md#設定と問題が起きたとき)を参照してください。

## 関連ドキュメント

- [全体 Docker Compose 環境の操作手順](full-compose.md)
- [DB 専用環境・ホスト側での起動手順](docker-compose.md)
- [検証済みの構成と未検証事項](full-compose.md#動作確認)
