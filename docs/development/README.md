# 開発ドキュメント

設備点検管理システムのセットアップ、開発環境、開発手順に関するドキュメントを管理します。

## ドキュメント一覧

| ドキュメント                                                      | 内容                                                                      |
| ----------------------------------------------------------------- | ------------------------------------------------------------------------- |
| [開発ガイド](development-guide.md)                                | プロジェクト全体の開発手順、Git 運用、ビルド、テスト、コード品質管理      |
| [ログインと動作確認](local-setup.md)                              | テストアカウント、ログイン方法、主要機能の動作確認手順                    |
| [アプリのセットアップと起動](full-compose.md)                     | Windows・Linux/WSL におけるアプリのセットアップ、起動、停止、削除手順     |
| [全体 Docker Compose 技術ガイド](full-compose-technical-guide.md) | 全体実行環境の仕組み、ランチャーの内部処理、手動操作、復旧手順            |
| [DB 専用 Docker Compose 開発ガイド](docker-compose.md)            | PostgreSQL を Docker で実行し、アプリケーションをホスト環境で開発する手順 |

## 関連ドキュメント

実施した検証の結果および未検証項目は、以下のドキュメントを参照してください。

- [全体 Docker Compose の検証記録](../verification/full-compose-verification.md)
- [DB 専用 Docker Compose の検証記録](../verification/docker-compose-verification.md)
