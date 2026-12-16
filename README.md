# 設備点検管理システム

**Equipment Inspection System**

![Java 21](https://img.shields.io/badge/Java-21-38618C?style=flat)
![Spring Boot](https://img.shields.io/badge/Spring_Boot-38618C?style=flat)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-38618C?style=flat)
![Docker](https://img.shields.io/badge/Docker-38618C?style=flat)
![AWS](https://img.shields.io/badge/AWS-38618C?style=flat)
![Terraform](https://img.shields.io/badge/Terraform-38618C?style=flat)

## システム概要

工場設備の情報、点検項目、点検結果を一元管理する Web アプリケーションです。

管理者は設備と点検基準を整備し、点検担当者は現場での点検結果を記録します。どちらも設備ごとの点検履歴を確認できます。

管理者ダッシュボード（合成デモデータ）

![設備検索と新規登録ボタンがある管理者ダッシュボード](docs/images/screenshots/dashboard-admin.png)

[アプリを試す](#アプリを試す) · [主要機能](#主要機能) · [設計・実装で重視したこと](#設計実装で重視したこと)

## アプリを試す

Docker Compose がアプリとデータベースをまとめて起動するため、**Java と PostgreSQL を個別にインストールする必要はありません。**

### Windows で試す

実行前に、次の条件を確認してください。

- Windows 11 が Docker Desktop の公式動作要件を満たしていること。 [Windows 版の公式動作要件](https://docs.docker.com/desktop/setup/install/windows-install/)
- Docker Desktop を Linux コンテナーモードで使うこと。
- Docker Engine 28 以降と、`start --wait-timeout` に対応した Docker Compose が使えること。 [対応バージョン](docs/development/full-compose-technical-guide.md#実行環境)
- 組織が管理する端末では、導入の可否と必要なライセンス契約を管理者に確認すること。

<details>
<summary>Docker Desktop の導入権限と利用条件</summary>

インストール方法や初回設定によっては管理者権限が必要です。Docker Desktop は組織や利用目的によって有料契約が必要です。 [Windows 版の導入手順と権限](https://docs.docker.com/desktop/setup/install/windows-install/)・[Docker Desktop の利用条件](https://docs.docker.com/subscription-billing/desktop-license/)

</details>

1. Docker Desktop をインストールして起動します。
2. GitHub の **Code → Download ZIP** から ZIP をダウンロードし、すべて展開します。
3. 展開先の `windows` フォルダーを開き、`setup-local-environment.bat` をダブルクリックして完了を待ちます。

   > Windows のセキュリティ警告が表示される場合があります。実行前にバッチファイルの内容をご確認ください。所属組織のセキュリティポリシーに従い、実行の可否をご判断ください。

4. 同じフォルダーの `start-local-environment.bat` をダブルクリックします。準備ができるとログイン画面が開きます。
5. **[ログインと動作確認（テストアカウント）](docs/development/local-setup.md#ログインして試す)** に記載されているアカウントでログインします。

### 停止・再起動・削除

- **停止・再起動**では、登録データが残ります。
- **削除**を確認すると、このフォルダー専用の環境と登録データが削除されます。削除したデータは元に戻せません。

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

| 機能 | できること |
| --- | --- |
| 設備管理 | 設備を探し、設置場所などの基本情報を確認する。 |
| 点検管理 | 設備ごとの基準に沿って点検結果を記録し、自動判定を確認する。 |
| 履歴管理 | 設備ごとに過去の点検日時、担当者、入力値、判定を振り返る。 |
| 権限管理 | 管理者は設備の登録・編集と点検項目・基準の設定を行い、点検担当者は点検を記録する。 |

## 画面紹介

### 認証

メールアドレスとパスワードでログインします。

![メールアドレスとパスワードの入力欄があるログイン画面](docs/images/screenshots/login.png)

### 権限管理

- **共通** — ダッシュボードで設備を検索し、詳細や履歴を開きます。
- **管理者（ADMIN）** — 「新規登録」から設備を登録し、設備詳細から編集や点検項目の設定に進みます。
- **点検担当者（INSPECTOR）** — 設備ごとの「点検する」から点検を記録します。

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

設備台帳と点検記録を別々に管理すると、対象設備の過去の点検結果を探すのに手間がかかります。担当者の判断に任せると、同じ点検項目でも判定基準をそろえにくくなります。

このアプリは、設備に点検項目と履歴をひも付け、記録から振り返りまでを一つの流れで扱えるようにします。結果は事前に設定した基準で判定します。

## 使用技術

| 分野             | 技術                                                         |
| ---------------- | ------------------------------------------------------------ |
| アプリケーション | Java 21、Spring Boot、Spring MVC、Spring Security            |
| 画面             | Thymeleaf、HTML、CSS                                         |
| データ           | Spring Data JPA、PostgreSQL 17                               |
| ビルド・検証     | Maven Wrapper、JUnit、Spring Boot Test、Spotless、Checkstyle |
| 実行環境・自動化 | Docker Compose、GitHub Actions、Terraform、AWS               |

## システム構成

ブラウザーから Spring Boot アプリケーションにアクセスします。アプリケーションは Thymeleaf で画面を生成し、Spring Data JPA を通じて PostgreSQL を読み書きします。

### ローカル環境（標準構成）

Docker Compose でアプリケーションと PostgreSQL をまとめて起動します。ブラウザーはローカルアドレスからアプリケーションに接続し、アプリケーションは Docker 内のネットワークを経由して PostgreSQL に接続します。

### 開発者向け環境

PostgreSQL を Docker で動かし、アプリケーションをホスト側で起動します。Java のコードをホスト上で実行・デバッグするときに使う構成です。

### AWS 向け構成

Terraform で ALB、ECS on Fargate、RDS for PostgreSQL、ECR などを定義しています。ALB がリクエストを ECS 上のアプリケーションに転送し、アプリケーションが RDS に接続する構成です。 [AWS 構成設計](docs/design/05-aws-architecture.md)

## 設計・実装で重視したこと

### 認証・認可によるアクセス制御

Spring Security でログインを扱い、利用者のロールに応じてアクセスを制御します。

- 画面では、ロールに応じて操作ボタンを表示します。
- サーバー側では、リクエスト先ごとに操作に必要な権限を確認します。
- 点検担当者が設備登録画面の URL を直接開いた場合も、サーバー側でアクセスを拒否します。

### アプリケーションの責務分離

| 層 | 責務 |
| --- | --- |
| Controller | リクエストを受け、画面や API の応答を返す。 |
| Service | 設備の登録や点検結果の判定などの業務ルールを扱う。 |
| Repository | データベースから検索し、データを保存する。 |

業務ルールを Service に置くことで、画面処理から独立してテストできます。

### 点検結果の自動判定

- 数値は、設定された下限・上限と比較します。
- 「はい／いいえ」は、正常として設定した値と照合します。

担当者が変わっても、同じ点検項目には同じ基準を適用できます。 [自動判定の仕様](docs/development/development-guide.md#点検結果の自動判定)

### ローカル環境におけるDB初期化の保護

ローカルのセットアップ手順では、アプリケーションの DB 初期化処理を使って次の確認を行います。

- 明示的な初回初期化は、空の DB に限って実行します。
- DB 単位のロックを取得し、同じ DB の初期化が同時に実行されるのを防ぎます。
- 初期化の中断を示すマーカーが残っている場合は、通常起動を拒否します。
- 初期化済みの DB には、デモデータを再投入しません。

### ローカル環境の分離とデータ保持

- Windows と Linux／WSL のランチャーで、作業フォルダーごとにセットアップ・起動・停止・削除を行います。
- 登録データは、各環境専用の DB ボリュームに保存します。
- 停止や再起動でもボリュームを保持するため、登録データが残ります。
- 削除時はランチャーが対象環境を確認し、利用者の明示的な承認を求めます。 [ランチャーの構成と復旧](docs/development/full-compose-technical-guide.md#ランチャーの構成と復旧)

## テスト・CI/CD

### 自動テスト

- ロール別のアクセス制御、設備の登録・編集、点検結果の判定・保存、DB 初期化をテストします。
- ランチャーの Docker 接続先の選択や、ホスト側での起動にはシェルの回帰テストがあります。

### CI（継続的インテグレーション）

GitHub Actions は、`dev`・`main` への Pull Request やプッシュを対象に、変更内容に応じてチェックを実行します。

- Java 関連の変更では、Spotless の書式チェックと Maven の `verify` を実行します。
- Terraform 関連の変更では、書式と構成を確認します。

### CD（AWSへのデプロイ）

AWS 向けのワークフローは、対象ファイルの変更が `main` にプッシュされたとき、または手動実行時に起動します。ビルドとテストの後、ECS サービスが稼働中で安定したことを確認できた場合に、イメージを ECR に登録して ECS を更新します。 [CI/CD の設計](docs/design/07-ci-cd-overview.md)

### 開発フロー

GitHub Issue を起点とし、必要に応じて設計を確認してから実装と検証を行います。Pull Request で変更内容と検証結果を共有し、レビューと CI を経て `dev` に統合します。 [開発フロー](docs/development/development-guide.md#開発フロー)

## 関連ドキュメント

| 目的          | ドキュメント                                                                                                                                                                                             |
| ------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| システム設計  | [システム概要](docs/system-overview.md)・[画面設計](docs/design/04-screen-design.md)・[テーブル定義](docs/design/03-table-definition.md)                                                                 |
| ローカル起動  | [Windows のセットアップと動作確認](docs/development/local-setup.md)・[Windows／Linux・WSL の起動](docs/development/full-compose.md)                                                                      |
| 開発・復旧    | [開発ガイド](docs/development/development-guide.md)・[全体 Docker Compose の技術ガイド](docs/development/full-compose-technical-guide.md)・[DB 専用環境とホスト起動](docs/development/docker-compose.md) |
| 検証記録      | [全体 Docker Compose・ランチャー](docs/verification/full-compose-verification.md)・[DB 専用環境・ホスト起動](docs/verification/docker-compose-verification.md)                                           |
| AWS・インフラ | [AWS 構成設計](docs/design/05-aws-architecture.md)・[Terraform の開発・運用手順](docs/development/terraform.md)                                                                                          |

## 開発状況・今後の予定

- **実装済み** — 設備の検索・登録・編集、点検項目の設定、点検記録と履歴表示、ロール別の画面・操作制御、ローカル起動ランチャー。
- **動作確認済み** — Windows と WSL のローカル環境で、両ロールのログイン、設備登録、点検記録と履歴表示、停止・再起動後のデータ保持を確認した記録があります。
  検証環境と確認範囲の詳細は、検証記録にまとめています。 [全体 Docker Compose の検証記録](docs/verification/full-compose-verification.md)
- **AWS** — インフラ定義とデプロイ用ワークフローがあります。
  現時点の稼働状況と外部公開の可否は未確認です。
- **今後の検討候補** — 点検履歴の CSV 出力や点検期限の通知は、画面設計書に記載している将来の検討項目です。 [未決事項・将来拡張](docs/design/04-screen-design.md#6-未決事項将来拡張)
