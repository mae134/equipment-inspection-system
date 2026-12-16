# 設備点検管理システム

**Equipment Inspection System**

![Java 21](https://img.shields.io/badge/Java-21-38618C?style=flat)
![Spring Boot](https://img.shields.io/badge/Spring_Boot-38618C?style=flat)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-38618C?style=flat)
![Docker](https://img.shields.io/badge/Docker-38618C?style=flat)
![AWS](https://img.shields.io/badge/AWS-38618C?style=flat)
![Terraform](https://img.shields.io/badge/Terraform-38618C?style=flat)

## システム概要

工場設備の情報、点検項目、点検結果を一元管理する Web アプリケーションです。設備管理者が設備と判定基準を登録し、点検担当者が測定値や確認結果を記録します。どちらの利用者も設備ごとの点検履歴を参照できます。

管理者ダッシュボード（合成デモデータ）

![設備検索と新規登録ボタンがある管理者ダッシュボード](docs/images/screenshots/dashboard-admin.png)

[アプリを試す](#アプリを試す) · [主要機能](#主要機能) · [技術的な工夫](#技術的な工夫)

## アプリを試す

Docker Compose がアプリとデータベースをまとめて起動するため、**Java と PostgreSQL を個別にインストールする必要はありません。**

### Windows で試す

**実行前に**、Windows 11 が Docker Desktop の公式動作要件を満たすことを確認してください。Linux コンテナーモード、Docker Engine 28 以降、対応する Docker Compose が必要です。管理端末では導入の可否と契約を管理者に確認してください。 [Windows 版の公式動作要件](https://docs.docker.com/desktop/setup/install/windows-install/)・[対応バージョン](docs/development/full-compose-technical-guide.md#実行環境)

<details>
<summary>Docker Desktop の導入権限と利用条件</summary>

インストール方法や初回設定によっては管理者権限が必要です。Docker Desktop は組織や利用目的によって有料契約が必要です。 [Windows 版の導入手順と権限](https://docs.docker.com/desktop/setup/install/windows-install/)・[Docker Desktop の利用条件](https://docs.docker.com/subscription-billing/desktop-license/)

</details>

1. Docker Desktop をインストールして起動します。
2. GitHub の **Code → Download ZIP** から ZIP をダウンロードし、すべて展開します。
3. 展開先の `windows` フォルダーを開き、`setup-local-environment.bat` をダブルクリックして完了を待ちます。

   > Windows のセキュリティ警告が表示されたら、本リポジトリから取得したファイルであることを確認し、信頼できる場合は「実行」を選択してください。

4. 同じフォルダーの `start-local-environment.bat` をダブルクリックします。準備ができるとログイン画面が開きます。
5. **[ログインと動作確認（テストアカウント）](docs/development/local-setup.md#ログインして試す)** に記載されているアカウントでログインします。

### 停止・再起動・削除

停止しても登録データは残ります。削除を確認すると、このフォルダー専用の環境と登録データが削除され、元に戻せません。

<details>
<summary>停止・再起動・削除の操作手順</summary>

展開先の `windows` フォルダーから、以下の操作を行えます。

| 操作   | ダブルクリックするファイル     |
| ------ | ------------------------------ |
| 停止   | `stop-local-environment.bat`   |
| 再起動 | `start-local-environment.bat`  |
| 削除   | `remove-local-environment.bat` |

</details>

## 主要機能

- **設備管理** — 設備を検索し、設置場所などの基本情報を確認できます。管理者は設備の登録・編集ができます。
- **点検管理** — 管理者が設備ごとに点検項目と正常条件を設定し、点検担当者が測定値や確認結果を記録します。入力結果は設定に基づいて自動判定されます。
- **履歴管理** — 設備ごとに点検日時や担当者を確認し、過去の入力値と判定を振り返れます。
- **権限管理** — 管理者は設備や点検項目を管理し、点検担当者は設備一覧から点検を記録できます。どちらも設備と履歴を閲覧できます。

## 画面紹介

### 認証

メールアドレスとパスワードでログインします。

![メールアドレスとパスワードの入力欄があるログイン画面](docs/images/screenshots/login.png)

### 権限管理

両ロールのダッシュボードで設備を検索し、詳細や履歴を開けます。管理者（ADMIN）の画面には「新規登録」があり、設備詳細から設備の編集や点検項目の設定へ進めます。点検担当者（INSPECTOR）の画面には、設備ごとの「点検する」があります。

![設備ごとに点検するリンクがある点検担当者の設備一覧](docs/images/screenshots/dashboard-inspector.png)

管理者の画面は [冒頭のスクリーンショット](#システム概要) に掲載しています。

### 設備管理

登録画面で設備コードや設置場所などを入力します。詳細画面では登録内容を確認し、権限に応じた操作へ進みます。

![設備コード、設備名、設置場所などを入力する設備登録画面](docs/images/screenshots/equipment-create.png)

![設備の基本情報と関連操作へのリンクがある設備詳細画面](docs/images/screenshots/equipment-detail.png)

### 点検管理

対象設備を確認し、項目ごとの測定値や確認結果、必要に応じてコメントを入力します。

![対象設備と項目別の入力欄が表示された点検実施画面](docs/images/screenshots/inspection-record.png)

### 履歴管理

履歴一覧で点検日時と担当者を確認し、詳細を開いて項目ごとの記録と判定を参照します。

![設備ごとの点検日時と点検者が並ぶ履歴一覧](docs/images/screenshots/inspection-history.png)

![項目ごとの入力値と正常・異常の判定を表示する履歴詳細](docs/images/screenshots/inspection-history-detail.png)

## 開発背景・目的

設備台帳と点検記録を別々に管理すると、対象設備の過去の結果を探したり、担当者ごとの判定をそろえたりする手間がかかります。設備、点検項目、履歴をひも付け、事前に設定した基準で判定することで、記録から振り返りまでを同じ画面の流れで行えるようにしました。

## 使用技術

| 分野 | 技術 |
| --- | --- |
| アプリケーション | Java 21、Spring Boot、Spring MVC、Spring Security |
| 画面 | Thymeleaf、HTML、CSS |
| データ | Spring Data JPA、PostgreSQL 17 |
| ビルド・検証 | Maven Wrapper、JUnit、Spring Boot Test、Spotless、Checkstyle |
| 実行環境・自動化 | Docker Compose、GitHub Actions、Terraform、AWS |

## システム構成

ブラウザーから Spring Boot アプリケーションにアクセスします。アプリケーションは Thymeleaf で画面を生成し、Spring Data JPA を通じて PostgreSQL を読み書きします。

- **ローカルの標準構成**では、Docker Compose でアプリケーションと PostgreSQL を起動します。ブラウザーからはローカルアドレスでアプリケーションに接続し、PostgreSQL にはアプリケーションが Docker 内のネットワークから接続します。
- **開発者向けの構成**では、PostgreSQL のみを Docker で動かし、アプリケーションをホスト側で起動します。Java のコードをホスト上で実行・デバッグする際に使えます。
- **AWS 向けの構成**では、Terraform で ALB、ECS on Fargate、RDS for PostgreSQL、ECR などを定義しています。ALB から ECS のアプリケーションにリクエストを渡し、アプリケーションが RDS に接続する構成です。 [AWS 構成設計](docs/design/05-aws-architecture.md)

## 技術的な工夫

- **操作権限をサーバー側で制御**します。Spring Security でログインとルートごとの権限を設定し、画面上の操作ボタンもロールに応じて表示します。点検担当者が設備登録画面の URL を直接開いた場合も、サーバー側でアクセスを拒否します。
- **画面処理・業務ルール・データアクセスの責務を分け**ています。Controller がリクエストを受け、Service が登録や判定のルールを扱い、Repository が検索・保存を担います。画面処理から独立して判定ルールをテストできます。
- **点検結果は設定済みの正常条件で判定**します。数値は設定された上下限と比較し、「はい／いいえ」は正常とする値と照合します。判定を共通化することで、担当者が変わっても同じ基準を適用できます。 [自動判定の仕様](docs/development/development-guide.md#点検結果の自動判定)
- **初期化時のデータを保護**します。明示的な初回初期化は空の DB に限定します。DB 単位のロックで初期化の競合を防ぎ、中断を示す印が残っている場合は通常起動を止めます。既存 DB へのデモデータの再投入を避ける構成です。
- **作業フォルダーごとにローカル環境を分離**します。Windows と Linux／WSL にセットアップ・起動・停止・削除のランチャーを用意しています。各環境の DB は専用ボリュームに保持され、停止や再起動で登録データが残ります。削除には対象の確認と利用者の承認が必要です。 [ランチャーの構成と復旧](docs/development/full-compose-technical-guide.md#ランチャーの構成と復旧)

## テスト・CI/CD

- **自動テスト**では、ロールによるアクセス制御、設備の登録・編集、点検結果の判定や保存、DB 初期化時の設定などを確認します。ランチャーの接続先選択やホスト起動にはシェルの回帰テストがあります。
- **GitHub Actions** では、変更対象に応じて Spotless と Maven の `verify`、または Terraform の書式・構成チェックを実行します。AWS 向けには、対象変更が `main` に入った際などに、ECS サービスの稼働を確認し、条件を満たした場合にイメージを ECR に登録して ECS を更新するワークフローがあります。 [CI/CD の設計](docs/design/07-ci-cd-overview.md)
- **開発は GitHub Issue を起点**とし、必要に応じて設計を確認してから実装・検証します。Pull Request で変更と検証結果を共有し、レビューと CI を経て `dev` に統合します。 [開発フロー](docs/development/development-guide.md#開発フロー)

## 関連ドキュメント

| 目的 | ドキュメント |
| --- | --- |
| システム設計 | [システム概要](docs/system-overview.md)・[画面設計](docs/design/04-screen-design.md)・[テーブル定義](docs/design/03-table-definition.md) |
| ローカル起動 | [Windows のセットアップと動作確認](docs/development/local-setup.md)・[Windows／Linux・WSL の起動](docs/development/full-compose.md) |
| 開発・復旧 | [開発ガイド](docs/development/development-guide.md)・[全体 Docker Compose の技術ガイド](docs/development/full-compose-technical-guide.md)・[DB 専用環境とホスト起動](docs/development/docker-compose.md) |
| 検証記録 | [全体 Docker Compose・ランチャー](docs/verification/full-compose-verification.md)・[DB 専用環境・ホスト起動](docs/verification/docker-compose-verification.md) |
| AWS・インフラ | [AWS 構成設計](docs/design/05-aws-architecture.md)・[Terraform の開発・運用手順](docs/development/terraform.md) |

## 開発状況・今後の予定

- **実装済み** — 設備の検索・登録・編集、点検項目の設定、点検記録と履歴表示、ロール別の画面・操作制御、ローカル起動ランチャー。
- **動作確認済み** — Windows と WSL のローカル環境で、両ロールのログイン、設備登録、点検記録と履歴表示、停止・再起動後のデータ保持を確認した記録があります。検証した環境と範囲は [全体 Docker Compose の検証記録](docs/verification/full-compose-verification.md) に記載しています。
- **AWS** — インフラ定義とデプロイ用ワークフローがあります。現時点の稼働状況や外部公開の可否は未確認です。
- **今後の検討候補** — 点検履歴の CSV 出力や点検期限の通知は、画面設計書に記載している将来の検討項目です。 [未決事項・将来拡張](docs/design/04-screen-design.md#6-未決事項将来拡張)
