# Windows 11 でローカル開発環境をセットアップする

Windows 11 上の WSL 2 と Ubuntu 24.04 LTS を使う。Ubuntu では Java 21 と PostgreSQL クライアント 16 以上が必要。Docker Desktop 同梱の Compose が PostgreSQL 17 を起動し、Maven Wrapper がビルドに必要な Maven を取得する。AWS の設定や認証情報は不要。

Windows は Docker がサポートする 64 ビットのサービス期間内のリリース（23H2、ビルド 22631 以上）、メモリ 8 GB、ハードウェア仮想化が必要。Docker の WSL 最低要件は 2.1.5。新規の Ubuntu イメージ導入には Canonical の要件に従い WSL 2.4.10 以上を使う。Docker が Early Access として配布している Arm 版は自動導入の対象外。 [Docker Desktop の要件](https://docs.docker.com/desktop/setup/install/windows-install/)・[Canonical の Ubuntu 導入手順](https://ubuntu.com/wsl/docs/stable/howto/install-ubuntu-wsl2/)

## 自動セットアップ

1. GitHub でセットアップスクリプトを含む改訂を開く。開発中は `docs/3-local-setup-and-startup` ブランチを選び、ファイル表示で `y` キーを押してコミット固定の URL に切り替える。`scripts/install-windows.ps1` を開き、`Download raw file` でダウンロードする。URL のコミット SHA（40 桁）を控える。メモ帳でダウンロードした内容を開き、実行前に確認する。 [作業ブランチのスクリプト](https://github.com/mae134/equipment-inspection-system/blob/docs/3-local-setup-and-startup/scripts/install-windows.ps1)
2. スタートメニューから通常の **Windows PowerShell** を開く。次の例はダウンロード先が既定のフォルダーの場合。コメントで示した SHA を実際の値に変えて実行する。ダウンロードしたファイルがブロックされている場合は、内容を確認済みのそのファイルだけをプロパティの「許可する」で解除する。組織の実行ポリシーが実行を許可しない場合は管理者に確認するか、下記の手動手順を使う。

   ```powershell
   # ここに控えたコミット SHA を入れる
   $revision = 'コミットSHA'
   & "$HOME\Downloads\install-windows.ps1" -Revision $revision
   ```

3. 各段階の変更予定を読み、進める場合だけ `y` と Enter を入力する。Enter のみ、または `n` は中止。WSL の導入や更新では Windows の管理者承認と再起動が必要になることがある。再起動後は同じコマンドを再実行する。Ubuntu の初回画面では Linux ユーザー名とパスワードを作り、`exit` で戻る。Docker Desktop の利用条件は自分で確認・同意し、必要なら `Settings → Resources → WSL Integration` で `Ubuntu-24.04` を有効にする。未完了の案内で処理が止まったら、対応後に同じコマンドを再実行する。
4. Ubuntu 内では不足パッケージを表示して承認を求める。必要な `sudo` の確認には Linux のパスワードを使う。新規時は `.env` とローカル DB を用意し、空の DB を初期化する直前に改めて確認する。準備完了の URL が表示されたら、**Windows のブラウザ**で開く。初回の開発用ログインは `admin@example.com` または `inspector@example.com`、パスワードは `password`。既存 DB では登録済みのアカウントを使う。
5. アプリを止めるには起動端末で `Ctrl+C` を押す。DB も止める場合は Ubuntu でリポジトリに移動して `docker --context default compose stop postgres` を実行する。再開時は Docker Desktop を起動し、**Ubuntu のターミナル**で以下を実行する。

   ```bash
   cd ~/equipment-inspection-system
   ./scripts/setup-local.sh
   ```

既存のチェックアウトから依存関係を確認する場合は、Ubuntu で `./scripts/install-local.sh` を実行する。Windows のスクリプトは対象の改訂・接続先が一致する既存チェックアウトを再利用する。別改訂や変更があるときは処理を止めるので、使用するチェックアウトを確認してから Ubuntu の手順へ進む。

## テストとトラブルシューティング

Ubuntu のリポジトリルートで `bash scripts/tests/local/run-local.test.sh`、`bash scripts/tests/local/setup-local.test.sh`、`./mvnw verify` を実行する。Windows 側のモックテストは PowerShell で `scripts/tests/local/install-windows.test.ps1` を実行する。

Docker に接続できないときは Docker Desktop の起動、利用条件への同意、対象 Ubuntu への WSL 統合を確認する。初期化中断やポート競合が報告された場合は、表示された案内と [技術ガイド](docker-compose.md#5-よくあるエラー) を確認する。既存の設定と DB は保持される。

## 手動で構築する場合

自動手順で進めない場合は、以下の PowerShell と Ubuntu の手順を使用する。自動手順をクリーンな Windows で検証できた範囲と、既存の手動確認記録は [技術ガイド](docker-compose.md#6-動作確認記録) を参照。

### 手動 1. WSL 2 と Ubuntu 24.04 LTS をインストールする

Windows のスタートメニューで「PowerShell」を検索し、「管理者として実行」を選ぶ。ユーザーアカウント制御が表示されたら許可し、**管理者の Windows PowerShell** で実行する。

```powershell
wsl --install -d Ubuntu-24.04
```

インストール後に Windows を再起動する。再起動後、スタートメニューから「Windows PowerShell」を通常どおり開き、次を実行する。WSL の更新時にユーザーアカウント制御が表示されたら許可する。すでに WSL が有効な場合も、`wsl --list --online` で `Ubuntu-24.04` を確認し、未導入なら上のインストールコマンドで追加できる。

```powershell
wsl --update
wsl --version
wsl --list --verbose
```

`wsl --list --verbose` の `Ubuntu-24.04` の行で `VERSION` が `2` であることを確認する。`1` の場合は PowerShell で `wsl --set-version Ubuntu-24.04 2` を実行し、もう一度確認する。WSL 2 が起動せず仮想化に関するエラーが出る場合は、PC の UEFI（BIOS）で仮想化が有効か確認する。設定変更後は Windows を再起動する。 [Microsoft の WSL インストール手順](https://learn.microsoft.com/ja-jp/windows/wsl/install)・[Canonical の Ubuntu on WSL 導入手順](https://ubuntu.com/wsl/docs/stable/howto/install-ubuntu-wsl2/)

### 手動 2. Ubuntu を開いて Linux ユーザーを作成する

スタートメニューで「Ubuntu 24.04 LTS」を開く。または、**通常の Windows PowerShell** で次を実行する。

```powershell
wsl -d Ubuntu-24.04
```

初回は画面の案内に従って Linux のユーザー名とパスワードを設定する。パスワードを入力しても画面には文字が表示されない。入力後に Enter を押し、確認のためにもう一度入力する。このパスワードは後の `sudo` で使う。Windows のサインイン、ローカル DB、アプリのログインにはそれぞれ別の認証情報を使う。 [Microsoft の Linux ユーザー初期設定](https://learn.microsoft.com/ja-jp/windows/wsl/setup/environment#set-up-your-linux-username-and-password)

ユーザー名に続く `$` のプロンプトが表示されたら Ubuntu に入っている。**Ubuntu のターミナル**で次を実行し、`VERSION_ID="24.04"` を確認する。PowerShell から開いた場合や作業場所が分からなくなった場合も、`cd ~` で Ubuntu 側のホームに戻れる。

```bash
cd ~
cat /etc/os-release
```

### 手動 3. Ubuntu にコマンドと JDK をインストールする

**Ubuntu のターミナル**で実行する。`sudo` は Ubuntu 内でパッケージを導入するために使い、求められたら「手動 2」 で作成した Linux パスワードを入力する。パッケージの確認画面では内容を確認して続行する。

```bash
sudo apt update
sudo apt install git openjdk-21-jdk bash coreutils util-linux postgresql-client-16 nano curl unzip ca-certificates
```

`coreutils` は `timeout`、`util-linux` は `flock` を提供する。PostgreSQL のクライアントは `psql` と `pg_isready` を提供し、サーバーは後で Docker Compose から起動する。`nano` は設定ファイル編集用、`curl`・`unzip`・`ca-certificates` は Wrapper の取得・展開や接続確認に使う。Maven はリポジトリ同梱の Maven Wrapper が取得する。 [PostgreSQL 16 のクライアント設定](https://www.postgresql.org/docs/16/libpq-envars.html)・[Apache Maven Wrapper](https://maven.apache.org/tools/wrapper/)

同じターミナルで各コマンドのパスを確認し、`java` と `javac` が 21、`psql` と `pg_isready` が 16 以上であることを確認する。

```bash
command -v git java javac bash timeout flock psql pg_isready nano curl unzip
git --version
java -version
javac -version
bash --version
timeout --version
flock --version
psql --version
pg_isready --version
```

### 手動 4. Windows に Docker Desktop をインストールする

1. [Docker Desktop for Windows の公式ダウンロード・インストールページ](https://docs.docker.com/desktop/setup/install/windows-install/) でシステム要件を確認し、PC のアーキテクチャに合うインストーラーをダウンロードする。`wsl --version` の WSL 自体のバージョンは 2.1.5 以上が必要。
2. Windows でインストーラーを開き、ユーザー単位のインストールを選ぶ。この方式での Docker Desktop のインストールに管理者権限は不要。全ユーザー向けのインストールを選んだ場合は管理者権限が必要。インストーラーにサインアウトや再起動を求められたら、指示に従う。
3. スタートメニューから Docker Desktop を起動し、初回画面の案内に従う。`Settings → General` で `Use WSL 2 based engine` を有効にする。環境によっては有効化済みでこの項目が表示されない。
4. `Settings → Resources → WSL Integration` で `Ubuntu-24.04` の統合を有効にし、`Apply` または `Apply & restart` を選ぶ。統合画面が表示されず Windows コンテナーを使用している場合は、通知領域の Docker メニューで `Switch to Linux containers` を選ぶ。

Docker Compose は Docker Desktop に含まれる。Docker Desktop を起動した状態で Ubuntu のターミナルを開き直し、**Ubuntu のターミナル**で Docker Engine に接続できることと Compose のバージョンが表示されることを確認する。以降の Docker 操作やアプリ起動は通常の Linux ユーザーで行う。 [Docker の WSL 2 バックエンド設定](https://docs.docker.com/desktop/features/wsl/)・[Docker Compose の導入](https://docs.docker.com/compose/install/)

```bash
docker --context default info --format '{{.ServerVersion}}'
docker compose version
```

### 手動 5. リポジトリの取得と設定

開発環境を構築する場合は 自動手順で確認したコミットが含まれるブランチを取得する。以下は作業ブランチの例。次を **Ubuntu のターミナル**で実行し、Ubuntu 側のホームディレクトリに作業コピーを作る。

```bash
cd ~
git clone --branch docs/3-local-setup-and-startup https://github.com/mae134/equipment-inspection-system.git
cd equipment-inspection-system
./mvnw --version
test -e .env || cp .env.example .env
chmod 600 .env
nano .env
```

`./mvnw --version` の初回実行時には Maven をダウンロードする。実行後に Maven のバージョンと Java 21 が表示されることを確認する。

`nano` が開いたら、矢印キーで `DB_PASSWORD=` の行に移動し、`=` の直後にローカル DB 専用のパスワードを入力する。初回は英大文字・英小文字・数字を組み合わせた十分に長い値なら、空白や引用符を付けずに入力できる。既存ボリュームを使う場合は、ボリューム作成時のパスワードを設定する。`Ctrl+O`（英字の O）、Enter の順で `.env` に保存し、`Ctrl+X` で閉じる。`.env` は Git 管理対象外。認証情報はコマンド履歴、Git、共有ログに記録しない。

| 変数                 | 設定                                                              |
| -------------------- | ----------------------------------------------------------------- |
| `DB_PASSWORD`        | 必須。記入形式は `.env.example` を参照                            |
| `LOCAL_DB_PORT`      | 任意。既定値 `5433`                                               |
| `LOCAL_HTTP_PORT`    | 任意。既定値 `8080`                                               |
| `APP_SEED_DEMO_DATA` | 任意。省略時はローカルで `true`、通常構成（AWS を含む）で `false` |

DB 名は `equipment_inspection`、DB ユーザー名は `equipment_user`。起動スクリプトは上記のローカル用設定を読み込み、`.env` をシェルコードとして実行しない。AWS 用の `ALERT_EMAIL` や AWS 認証情報の設定は不要。Compose を実行するシェルで `DB_PASSWORD` や `LOCAL_DB_PORT` を別途 export している場合は、先に解除する。

### 手動 6. PostgreSQL の起動と初期化

Docker Desktop を起動した状態で、「手動 5」 から続けて **Ubuntu のターミナル**のリポジトリルートで実行する。

```bash
docker --context default compose up -d postgres
docker --context default compose ps
```

`postgres` の状態が `healthy` になるまで待つ。確認するには `docker --context default compose ps` を再実行する。新しい空の DB なら、同じターミナルで初期化を開始する。

```bash
./scripts/run-local.sh --init
```

`postgres` が `healthy` になり、既定では `127.0.0.1:5433` がコンテナの `5432` に割り当てられる。スクリプトは接続受付、Compose のローカル DB と接続先の一致、DB 認証を確認する。空の DB の初期化に同意する場合は `y` を入力する。既存のテーブルがある場合は初期化を拒否する。すでにセットアップ済みなら通常起動へ進む。

初回はスキーマを作成し、ローカル専用の開発用ユーザーを登録する。共通の合成設備・点検項目の登録は `APP_SEED_DEMO_DATA` で制御する。設定する場合は引用符なしの小文字 `true` または `false` を指定する。空欄や他の値では起動に失敗する。

初期化の詳細と中断時の対処は [技術ガイドの DB 初期化方針](docker-compose.md#db-の初期化) を参照。

### 手動 7. ブラウザでの確認

起動ログに `Started EquipmentInspectionSystemApplication` が表示されたら、Ubuntu のターミナルを開いたまま Windows のブラウザ（Microsoft Edge など）で `http://localhost:8080/login` を開く。次の表から使うロールを選び、メールアドレスとパスワードを入力してログインする。起動スクリプトは JVM に `-Djava.net.preferIPv4Stack=true` を渡し、アプリケーションの待ち受けを WSL 内の `127.0.0.1` に限定する。`LOCAL_HTTP_PORT` を変更した場合は URL にも反映する。

| ロール    | 開発用メールアドレス    | ローカル専用の固定サンプルパスワード |
| --------- | ----------------------- | ------------------------------------ |
| ADMIN     | `admin@example.com`     | `password`                           |
| INSPECTOR | `inspector@example.com` | `password`                           |

ダッシュボードを開き、ADMIN で設備を管理できること、INSPECTOR で点検を記録して履歴を表示できることを確認する。これらの共通公開サンプル値は外部公開環境のアカウントに使わない。

### 手動 8. 通常起動・停止・再起動

Docker Desktop を起動し、**Ubuntu のターミナル**で `cd ~/equipment-inspection-system` を実行する。PostgreSQL を先に起動し、その後に Spring Boot を起動する。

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
