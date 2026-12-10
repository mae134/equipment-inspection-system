# ローカル開発環境のセットアップ

Windows 11 の PC で設備点検管理システムを起動し、ブラウザから試す手順です。

## 初回セットアップ

### 1. スクリプトをダウンロードする

1. [セットアップスクリプト `install-windows.ps1` を GitHub で開きます](https://github.com/mae134/equipment-inspection-system/blob/29f0e1bafb6efe3092927342e0c54bc963448d9a/scripts/install-windows.ps1)。
2. ファイル表示の右上にある **Raw ボタンの右隣のダウンロードアイコン（下向きの矢印）**を押し、Windows の「ダウンロード」フォルダーに保存します。
3. ダウンロードしたファイルを右クリックし、**「プログラムから開く」→「メモ帳」**で内容を確認します。ダブルクリックで開く操作は避けてください。Windows のセキュリティ警告は「プログラムから開く」でも出ることがあります。表示されたら、取得元がこのリポジトリで、開くアプリがメモ帳であることを確認してから進みます。

メモ帳を指定できない場合は、メモ帳を先に起動し、**「ファイル」→「開く」**で `install-windows.ps1` を選びます。ファイルが表示されないときは、ファイルの種類を「すべてのファイル」に切り替えます。

### 2. PowerShell を開く

1. Windows のスタートメニューで「Windows PowerShell」を検索します。
2. 通常どおり開きます。「管理者として実行」は選びません。

### 3. セットアップを実行する

**Windows PowerShell** で次を実行します。コマンドは手順1でダウンロードしたファイルに対応しています。「ダウンロード」以外に保存した場合は、スクリプトのパスを置き換えます。

```powershell
$revision = '29f0e1bafb6efe3092927342e0c54bc963448d9a'
& "$HOME\Downloads\install-windows.ps1" -Revision $revision
```

実行がブロックされた場合は、[PowerShell で実行がブロックされる](#powershell-で実行がブロックされる)を参照してください。

### 4. インストールを承認する

画面に表示される変更予定を確認します。進める場合は `y` と Enter を押します。保留する場合は Enter のみ、または `n` で中止できます。新しいデータベースを初期化する前にも、別の確認が表示されます。

対応する Ubuntu が複数ある場合は、使う環境の番号を入力します。追加の操作が必要なときは画面の案内に従います。再起動を求められたら、Windows の再起動後に手順3と同じコマンドを実行します。Ubuntu のユーザー作成や Docker Desktop の設定で迷ったら、[補足事項](#補足事項)を確認してください。

### 5. ブラウザでアプリケーションを開く

`Application ready:` と表示されたら、その後に続く URL を **Windows のブラウザ**で開きます。起動に使ったターミナルは開いたままにします。ログイン画面が表示されたら、次のアカウントを使います。

## ログイン情報

| ロール | メールアドレス | パスワード |
| --- | --- | --- |
| ADMIN（設備の管理） | `admin@example.com` | `password` |
| INSPECTOR（点検の記録） | `inspector@example.com` | `password` |

上記は初回に作られるローカル開発用アカウントです。既存のデータベースでは、登録済みのアカウントを使います。サンプルの認証情報は外部公開環境で使用しないでください。

## アプリケーションの停止・再起動

### アプリケーションを止める

起動に使ったターミナルで `Ctrl+C` を押し、終了を待ちます。

### データベースを止める

アプリケーションが終了してから、**Ubuntu のターミナル**で実行します。以下は自動セットアップの作業場所です。別の場所に取得した場合は、そのディレクトリを使います。通常の停止には `stop` を使い、データを保存しているボリュームは削除しないでください。

```bash
cd ~/equipment-inspection-system
docker --context default compose stop postgres
```

### 再起動する

1. Windows で Docker Desktop を起動します。
2. セットアップで使用した WSL 環境を開き、その **Ubuntu のターミナル**で次を実行します。開き方は [補足事項](#補足事項)を参照してください。

   ```bash
   cd ~/equipment-inspection-system
   ./scripts/setup-local.sh
   ```

3. 表示された作業内容を承認します。`Application ready:` の後に表示された URL を開きます。

## 動作環境・システム要件

| 項目 | 要件 |
| --- | --- |
| Windows | Docker がサポートするサービス期間内の 64 ビット Windows 11（23H2、ビルド22631以上）、メモリ8 GB、ハードウェア仮想化 |
| WSL と Ubuntu | WSL 2 上の Ubuntu 24.04 LTS。Docker Desktop の最低要件は WSL 2.1.5。新規 Ubuntu イメージの導入には WSL 2.4.10 以上 |
| Docker | WSL 2 バックエンドの Docker Desktop と同梱の Docker Compose。Early Access の Arm 版は自動導入の対象外 |
| Ubuntu 側のツール | JDK 21、PostgreSQL クライアント16以上、Git など。Maven は同梱の Maven Wrapper が取得 |
| データベース | Docker Compose で起動する PostgreSQL 17 |

初回はインターネット接続が必要です。AWS の設定や認証情報は不要です。 [Docker Desktop の要件](https://docs.docker.com/desktop/setup/install/windows-install/)・[Canonical の Ubuntu 導入手順](https://ubuntu.com/wsl/docs/stable/howto/install-ubuntu-wsl2/)

構築済みの Windows／WSL では起動とログインを確認済みです。開発ツールが未導入の Windows での一連のインストール、ダウンロードしたスクリプトからの実クローン、Windows 再起動後の再開は未検証です。 [動作確認記録](docker-compose.md#6-動作確認記録)

## 補足事項

- **Windows の承認と再試行** — WSL の導入や更新で管理者承認が表示されることがあります。変更内容を確認して許可します。再起動や手動対応で中断した場合は、対応後に同じスクリプトを同じ SHA で実行します。
- **Ubuntu の初回設定** — 画面に従って Linux のユーザー名とパスワードを作成し、端末に `exit` と入力して PowerShell に戻ります。パスワード入力中は文字が表示されません。`sudo` を求められたときは、この Linux パスワードを使います。 [Microsoft の Linux ユーザー初期設定](https://learn.microsoft.com/ja-jp/windows/wsl/setup/environment#set-up-your-linux-username-and-password)
- **Docker Desktop の初回設定** — 利用条件を確認し、同意する場合は Docker Desktop の画面で操作します。必要に応じて `Settings → Resources → WSL Integration` でセットアップに表示された登録名（例 `Ubuntu`）を有効にし、設定を適用します。 [Docker の WSL 2 バックエンド設定](https://docs.docker.com/desktop/features/wsl/)
- **既存環境の再利用** — WSL 2 上の Ubuntu 24.04 は、`Ubuntu` など登録名が異なる場合も再利用できます。既存の `.env` や DB は保持されます。自動取得先は Ubuntu の `~/equipment-inspection-system` です。別のリポジトリ、別の SHA、または未コミットの変更がある場合は停止します。利用するチェックアウトを自分で確認し、必要ならそのディレクトリで下のコマンドを実行します。
- **別のバージョンを試す場合** — GitHub で対象ブランチの `scripts/install-windows.ps1` を開き、`y` キーでコミット固定の URL に切り替えてからダウンロードします。新しい URL の SHA を手順3の `-Revision` に渡します。 [GitHub のコミット固定リンク](https://docs.github.com/ja/repositories/working-with-files/using-files/getting-permanent-links-to-files)

使用した環境を開くには、**Windows PowerShell** で登録名を確認します。

```powershell
wsl --list --verbose
```

セットアップに表示された名前を指定します。次は登録名が `Ubuntu` の例です。

```powershell
wsl -d "Ubuntu"
```

既存のチェックアウトで依存関係の確認から始める場合は、**Ubuntu のターミナル**でそのディレクトリに移動して実行します。

```bash
./scripts/install-local.sh
```

## トラブルシューティング

### PowerShell で実行がブロックされる

「このシステムではスクリプトの実行が無効になっている」または「ファイルはデジタル署名されていません」などと表示された場合は、**Windows PowerShell** で現在の実行ポリシーを確認します。

```powershell
Get-ExecutionPolicy -List
```

`RemoteSigned` は、インターネットから取得したファイルに署名を求めるため、ダウンロードした未署名のスクリプトを拒否することがあります。 [Microsoft の実行ポリシー](https://learn.microsoft.com/ja-jp/powershell/module/microsoft.powershell.security/about/about_execution_policies?view=powershell-5.1)

このリポジトリのリンクから取得したファイルであることを確認し、メモ帳で内容を確認済みの場合に限り、**Windows PowerShell** でそのファイルだけをブロック解除します。

```powershell
Unblock-File -LiteralPath "$HOME\Downloads\install-windows.ps1"
```

別の場所に保存した場合は、対象ファイルのパスに置き換えます。解除後は [セットアップの実行](#3-セットアップを実行する)のコマンドを再試行します。システムやユーザー全体の実行ポリシーを変更しないでください。組織のポリシーで実行できない場合は、管理者に相談するか [手動セットアップ](#手動セットアップ)を使います。 [Microsoft の Unblock-File](https://learn.microsoft.com/ja-jp/powershell/module/microsoft.powershell.utility/unblock-file?view=powershell-5.1)

### Docker やブラウザに接続できない

- **Docker に接続できない** — Docker Desktop の起動、利用条件への同意、対象の Ubuntu への WSL 統合を確認します。対応後に同じセットアップを再実行します。
- **起動が止まる・ブラウザで開けない** — `Application ready:` が出ているか、表示されたポートを含む URL を開いているか確認します。ポート競合や初期化中断の場合は、既存の設定と DB を保全し、復旧案内を参照してください。 [技術ガイドのトラブルシューティング](docker-compose.md#5-よくあるエラー)

## テストの実行

**Ubuntu のターミナル**で、リポジトリのディレクトリから実行します。

```bash
bash scripts/tests/local/run-local.test.sh
bash scripts/tests/local/setup-local.test.sh
./mvnw verify
```

Windows 導入処理のモックテストは、**Windows PowerShell** でリポジトリのディレクトリから実行します。

```powershell
& .\scripts\tests\local\install-windows.test.ps1
```

## 手動セットアップ

自動セットアップを実行できない場合に使います。導入済みの項目は省略できます。

### 1. WSL 2 と Ubuntu 24.04 LTS を用意する

すでに Ubuntu 24.04 を WSL 2 で使っている場合は、その環境を再利用できます。未導入の場合は **管理者として開いた Windows PowerShell** で次を実行し、Windows を再起動します。

```powershell
wsl --install -d Ubuntu-24.04
```

再起動後、**通常の Windows PowerShell** で確認します。更新時に管理者承認を求められた場合は、変更内容を確認します。

```powershell
wsl --update
wsl --version
wsl --list --verbose
```

使用する環境の登録名を確認し、`VERSION` が `2` であることを確かめます。仮想化のエラーが出た場合は PC の UEFI（BIOS）設定を確認します。 [Microsoft の WSL インストール手順](https://learn.microsoft.com/ja-jp/windows/wsl/install)

`VERSION` が `1` の場合は、既存環境のバックアップを取り、変換の影響を確認したうえで **Windows PowerShell** で実行します。

```powershell
wsl --set-version "Ubuntu-24.04" 2
```

以下は新規に導入した `Ubuntu-24.04` の例です。別の登録名を使う場合は、上の変換コマンドと次の起動コマンドの名前を置き換えます。起動後、初回は Linux ユーザーを作成します。

```powershell
wsl -d Ubuntu-24.04
```

### 2. Ubuntu に必要なツールを導入する

**Ubuntu のターミナル**で実行します。`sudo` には作成した Linux ユーザーのパスワードを使います。

```bash
sudo apt update
sudo apt install git openjdk-21-jdk bash coreutils util-linux iproute2 mawk sed postgresql-client-16 nano curl unzip ca-certificates
```

Ubuntu が 24.04、Java とコンパイラが 21、PostgreSQL クライアントが 16 以上と表示されることを確認します。

```bash
cat /etc/os-release
git --version
java -version
javac -version
psql --version
pg_isready --version
```

### 3. Docker Desktop を導入する

1. PC に対応するインストーラーを取得します。 [Docker Desktop の公式ダウンロード](https://docs.docker.com/desktop/setup/install/windows-install/)
2. インストーラーでユーザー単位のインストールと WSL 2 バックエンドを選びます。全ユーザー向けの導入には管理者権限が必要です。再起動やサインアウトを求められたら指示に従います。
3. Docker Desktop を起動し、利用条件を確認します。`Settings → General` で WSL 2 バックエンドを使い、`Settings → Resources → WSL Integration` で使用する登録名を有効にします。Windows コンテナーモードの場合は Linux コンテナーに切り替えます。

**Ubuntu のターミナル**を開き直し、Docker と Compose が利用できることを確認します。

```bash
docker --context default info --format '{{.ServerVersion}}'
docker compose version
```

### 4. リポジトリを取得し、ローカル設定を作る

**Ubuntu のターミナル**で実行します。新規に取得するときだけ次を使います。すでに同名のディレクトリがある場合は、先にその内容と改訂を確認してください。

```bash
cd ~
git clone https://github.com/mae134/equipment-inspection-system.git &&
  cd equipment-inspection-system &&
  git checkout --detach 29f0e1bafb6efe3092927342e0c54bc963448d9a
```

リポジトリのディレクトリで Wrapper を実行し、Java 21 が使われていることを確認します。

```bash
./mvnw --version
```

`.env` がない新規環境ではサンプルから作ります。既存ボリュームがある場合は、元の `.env` と DB パスワードを使ってください。元の設定が見つからない場合は先に復旧してください。認証情報をコマンド履歴、Git、共有ログに残さないでください。

```bash
test -e .env || cp .env.example .env
chmod 600 .env
nano .env
```

新規の場合は `DB_PASSWORD=` の直後にローカル DB 専用のパスワードを入力します。英大文字・英小文字・数字を組み合わせた十分に長い値は引用符なしで入力できます。`Ctrl+O`（英字の O）、Enter で保存し、`Ctrl+X` で閉じます。任意設定と書式は `.env.example` と技術ガイドを参照してください。 [設定と永続化](docker-compose.md#設定と永続化)

### 5. PostgreSQL を起動してアプリを開く

Docker Desktop を起動し、**Ubuntu のターミナル**のリポジトリルートで実行します。同じシェルで `DB_PASSWORD` や `LOCAL_DB_PORT` を別途設定している場合は、先に解除します。

```bash
docker --context default compose up -d postgres
docker --context default compose ps
```

`postgres` が `healthy` になるまで待ちます。**新しい空の DB の場合だけ**次を実行し、初期化する場合は `y` と Enter を押します。

```bash
./scripts/run-local.sh --init
```

**初期化済みの DB** を使う場合は次を実行します。

```bash
./scripts/run-local.sh
```

`Application ready:` の後に表示された URL を Windows のブラウザで開き、[ログイン情報](#ログイン情報)を使います。手動で再開するときも PostgreSQL を先に起動し、引数なしでランチャーを実行します。 [DB の初期化](docker-compose.md#db-の初期化)
