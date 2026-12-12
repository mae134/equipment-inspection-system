# 設備点検管理システム

設備情報、点検項目、点検結果および点検履歴を管理するWebアプリケーションです。

## アプリケーションを試す

Windows 11 と Docker Desktop を使用して、ローカル環境でアプリケーションを起動できます。

Java、Maven、Git、PostgreSQL の個別インストールは不要です。

**[セットアップ・動作確認手順はこちら](docs/development/local-setup.md)**

## 開発者向けセットアップ

開発目的に応じて、以下の起動方式を選択できます。

| 起動方式                    | 説明                                           | 手順                                                   |
| --------------------------- | ---------------------------------------------- | ------------------------------------------------------ |
| 全体 Docker Compose（推奨） | アプリとDBをまとめて起動する                   | [セットアップ手順](docs/development/full-compose.md)   |
| DB専用 Docker Compose       | DBをDockerで起動し、アプリをホスト側で実行する | [セットアップ手順](docs/development/docker-compose.md) |

## Git運用

このリポジトリでは、以下のGitフローを採用しています。

```text
feature/*
fix/*
chore/*
      │
      ▼
     dev
      │
      ▼
     main
```

### 開発フロー

1. `dev` ブランチから作業ブランチを作成します。
2. 作業ブランチで実装・テストを行います。
3. `dev` ブランチ宛てにPull Requestを作成します。
4. GitHub ActionsによるCIが成功したことを確認します。
5. レビュー完了後、`dev` ブランチへマージします。
6. リリース時に `dev` から `main` へPull Requestを作成します。
7. レビューおよびCI成功後、`main` へマージします。

> **注意**
>
> `feature/*`、`fix/*`、`chore/*` ブランチから `main` へ直接Pull Requestを作成してはいけません。  
> 必ず一度 `dev` ブランチへマージした後、`dev` から `main` へPull Requestを作成してください。

## ブランチ保護

### main

- 直接Pushを禁止する
- Pull Request経由でのみ変更を反映する
- `dev` ブランチからのPull Requestのみ許可する
- 必須のGitHub Actionsが成功していることをマージ条件とする
- Force Pushを禁止する
- ブランチ削除を禁止する

### dev

- 直接Pushを禁止する
- Pull Request経由でのみ変更を反映する
- 必須のGitHub Actionsが成功していることをマージ条件とする
- Force Pushを禁止する

## GitHub Actions

現在、以下のGitHub Actionsを利用しています。

| ワークフロー       | 役割                                                                              |
| ------------------ | --------------------------------------------------------------------------------- |
| CI                 | Java 21環境でコードフォーマット、ビルド、テスト、および品質チェックを実行します。 |
| Validate PR Branch | `main` へのPull Requestが `dev` ブランチから作成されていることを検証します。      |

## ブランチの後片付け

Pull Requestのマージ後は、以下の手順でローカル環境を整理します。

1. GitHubでマージ済みのリモートブランチを自動削除します。
2. `scripts/finish-issue.sh` を実行します。

このスクリプトでは、以下の処理を自動で実行します。

- `dev` ブランチへ切り替え
- `origin/dev` の最新状態を取得
- 不要になったリモート追跡ブランチの削除
- マージ済みローカルブランチの削除

## 開発

### テスト実行

```bash
./mvnw test
```

### ビルド・品質チェック

```bash
./mvnw verify
```

## ユーザー運用

| 操作         | スクリプト                    | 手順                                                                      |
| ------------ | ----------------------------- | ------------------------------------------------------------------------- |
| ユーザー登録 | `scripts/user/create-user.sh` | [User Registration Runbook](docs/operations/user-registration-runbook.md) |
| ユーザー削除 | `scripts/user/delete-user.sh` | [User Deletion Runbook](docs/operations/user-deletion-runbook.md)         |

## コード品質

このプロジェクトでは、コード品質を維持するために以下のツールを使用しています。

| ツール         | 目的                                           |
| -------------- | ---------------------------------------------- |
| Spotless       | Javaコードのフォーマットを統一                 |
| Checkstyle     | コーディングルール・静的解析                   |
| GitHub Actions | Push・Pull Request時に自動で品質チェックを実行 |

## API

現在実装済みのAPIです。

| メソッド | エンドポイント                                      | 説明                                       |
| -------- | --------------------------------------------------- | ------------------------------------------ |
| POST     | `/api/equipment`                                    | 設備を登録する                             |
| GET      | `/api/equipment`                                    | 設備一覧を取得する                         |
| GET      | `/api/equipment/{id}`                               | 設備詳細を取得する                         |
| PUT      | `/api/equipment/{id}`                               | 設備情報を更新する                         |
| DELETE   | `/api/equipment/{id}`                               | 設備を削除する                             |
| POST     | `/api/inspections`                                  | 点検を登録する                             |
| GET      | `/api/inspections`                                  | 点検一覧を取得する                         |
| GET      | `/api/inspections/{id}`                             | 点検詳細を取得する                         |
| PUT      | `/api/inspections/{id}`                             | 点検情報を更新する                         |
| DELETE   | `/api/inspections/{id}`                             | 点検を削除する                             |
| POST     | `/api/inspection-items`                             | 設備点検項目を登録する                     |
| GET      | `/api/inspection-items`                             | 設備点検項目一覧を取得する                 |
| GET      | `/api/inspection-items/{id}`                        | 設備点検項目を取得する                     |
| GET      | `/api/inspection-items/equipment/{equipmentId}`     | 設備ごとの点検項目一覧を取得する           |
| PUT      | `/api/inspection-items/{id}`                        | 設備点検項目を更新する                     |
| DELETE   | `/api/inspection-items/{id}`                        | 設備点検項目を削除する                     |
| POST     | `/api/inspection-results`                           | 点検結果を登録し、正常・異常を自動判定する |
| GET      | `/api/inspection-results`                           | 点検結果一覧を取得する                     |
| GET      | `/api/inspection-results/{id}`                      | 点検結果を取得する                         |
| GET      | `/api/inspection-results/inspection/{inspectionId}` | 点検ごとの結果一覧を取得する               |
| PUT      | `/api/inspection-results/{id}`                      | 点検結果を更新し、判定結果を再計算する     |
| DELETE   | `/api/inspection-results/{id}`                      | 点検結果を削除する                         |

### エラーレスポンス

| HTTPステータス  | 内容                                                                   |
| --------------- | ---------------------------------------------------------------------- |
| 400 Bad Request | 入力バリデーションエラー、点検結果の入力値不整合、設備整合性エラーなど |
| 404 Not Found   | 指定した設備、点検、点検項目、点検結果などが存在しない                 |
| 409 Conflict    | 設備コードなど一意制約対象の値が重複している                           |

### 点検結果の自動判定

点検結果はサーバー側で判定する。

- `NUMERIC`: 正常下限値・正常上限値と実測値を比較して `OK` / `NG` を判定する
- `BOOLEAN`: `normalBooleanValue` と入力値を比較して `OK` / `NG` を判定する
- `NOT_APPLICABLE`: 今回の点検で判定対象外の場合に使用する

### コードフォーマット

Javaコードを自動整形します。

```bash
./mvnw spotless:apply
```

フォーマットが適用されているか確認します。

```bash
./mvnw spotless:check
```

### 静的解析

コーディングルールに違反していないか確認します。

```bash
./mvnw checkstyle:check
```

### ビルド・テスト・品質チェック

ビルド、テスト、および品質チェックをまとめて実行します。

```bash
./mvnw verify
```

### CI

GitHub Actionsでは以下の順番で自動実行されます。

1. Spotlessによるフォーマットチェック
2. Maven Verify（コンパイル・テスト・パッケージ・Checkstyle）

## Git Hooks

このプロジェクトでは、Git Hooksの管理に **Husky**、コミットメッセージの検証に **Commitlint** を使用しています。

### セットアップ

依存ライブラリをインストールします。

```bash
npm install
```

Git Hooksは以下のコマンドで自動的にセットアップされます。

```bash
npm run prepare
```

### コミットメッセージ

Conventional Commits のルールに従ってコミットメッセージを記述してください。

例：

```text
feat: add inspection result API
fix: resolve login validation bug
refactor: simplify inspection service
docs: update README
test: add user service tests
chore: configure git hooks
```

### Hook一覧

| Hook       | 役割                                                               |
| ---------- | ------------------------------------------------------------------ |
| pre-commit | Spotlessによるコードフォーマットチェック                           |
| commit-msg | Conventional Commitsに従ったコミットメッセージを検証               |
| pre-push   | `./mvnw verify` を実行し、品質チェックを通過した場合のみPushを許可 |
