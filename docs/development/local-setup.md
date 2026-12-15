# Windows でのセットアップと動作確認

1. [README の「Windows で試す」](../../README.md#windows-で試す) の手順1に沿って、導入条件と利用条件を確認し、Docker Desktop を起動します。初回設定画面が表示されたら、画面の案内に従ってください。
2. GitHub の **Code → Download ZIP** から ZIP をダウンロードし、エクスプローラーで「すべて展開」します。
3. 展開先の `windows` フォルダーを開きます。
4. `setup-local-environment.bat` をダブルクリックし、完了を待ちます。初回はインターネット接続が必要で、準備に数分かかる場合があります。
5. `start-local-environment.bat` をダブルクリックします。準備ができるとログイン画面が開きます。

## ログインして試す

| 権限 | メールアドレス | パスワード |
| --- | --- | --- |
| 管理者 | `admin@example.com` | `password` |
| 点検担当者 | `inspector@example.com` | `password` |

管理者でログインすると、設備一覧の表示や設備の登録を試せます。点検担当者は、設備の点検を登録して履歴を確認できます。

## 次に使うとき

同じフォルダーで、目的に合ったファイルをダブルクリックします。

| 操作 | ファイル |
| --- | --- |
| 起動 | `start-local-environment.bat` |
| 停止 | `stop-local-environment.bat` |
| 削除 | `remove-local-environment.bat` |

停止後もデータは次回使えます。削除を確認すると、このフォルダー専用の環境とその登録データが削除されます。削除したデータは元に戻せません。

画面にエラーが表示された場合は、その案内に従ってください。解決しない場合は、表示されたメッセージを開発担当者に伝えてください。[開発者向けの復旧手順](full-compose-technical-guide.md#ランチャーの構成と復旧)
