# 13. ファイル転送とオブジェクトストレージ (S3)

`rsync` でのファイル同期と、`rclone` で作るS3互換サーバーの操作を扱います。

## 学ぶこと

- 差分だけを転送する同期と、削除の扱い
- バケットとキーの考え方
- 署名付きURL

## AWSとの対応

| S3 | この環境 |
|---|---|
| `aws s3 cp` | `rclone copy` |
| `aws s3 sync` | `rclone copy` (消さない) |
| `aws s3 sync --delete` | `rclone sync` (**消す**) |
| `aws s3 presign` | `rclone link` |
| アクセスキー | `--auth-key` で決めた値 |

同じ `sync` という名前でも、`rclone sync` は最初から削除を行います。

## 1. rsyncで同期する

```bash
mkdir -p ~/src
echo data > ~/src/a.txt
echo temp > ~/src/b.txt
rsync -av ~/src/ ~/backup/
rsync -av ~/src/ ~/backup/      # 変更がないので何も送らない
```

送信元の末尾の `/` で意味が変わります。

| 書き方 | 結果 |
|---|---|
| `rsync -a ~/src/ ~/backup/` | `~/backup/a.txt` (中身をコピー) |
| `rsync -a ~/src ~/backup/` | `~/backup/src/a.txt` (ディレクトリごとコピー) |

## 2. 削除も反映する

```bash
rm ~/src/b.txt
rsync -avn --delete ~/src/ ~/backup/    # -n: 実行せずに確認
rsync -av --delete ~/src/ ~/backup/
```

`--delete` を使うときは、必ず先に `-n` で確認します。送信元の指定を間違えると、送信先がすべて消えます。

コンテナへSSH経由で送ることもできます。ホストにも `rsync` が必要です。ホストで実行します (鍵は [02. SSH](02-ssh.md) で作ったもの)。

```sh
rsync -av -e 'ssh -i ~/.ssh/linuxandbox -p 2222' ./README.md learner@localhost:/tmp/
```

## 3. S3互換サーバーを起動する

```bash
sudo mkdir -p /srv/s3
sudo systemd-run --unit=lab-s3 rclone serve s3 /srv/s3 --addr 127.0.0.1:9000 --auth-key labkey,labsecret
rclone config create lab s3 provider=Rclone endpoint=http://127.0.0.1:9000 \
  access_key_id=labkey secret_access_key=labsecret
sleep 2
```

`lab:` が接続先の名前になります。本物のS3に変える場合も、違うのは設定だけで、以降の操作は同じです。

## 4. バケットを操作する

```bash
rclone mkdir lab:mybucket
rclone copy ~/src lab:mybucket/2026/12
rclone lsf -R lab:mybucket
rclone cat lab:mybucket/2026/12/a.txt
rclone check ~/src lab:mybucket/2026/12     # 内容が一致するか
```

S3に本物のディレクトリはありません。`2026/12/a.txt` 全体が1つのキー (名前) で、`/` で区切って見せているだけです。
S3でフォルダの名前を変えると、中のオブジェクトをすべてコピーして消す処理になります。

ファイルとの違い:

| | ファイルシステム (EBS) | オブジェクトストレージ (S3) |
|---|---|---|
| 一部だけの書き換え | できる | 通常は全体を置き換える |
| 使い方 | マウントして使う | HTTPのAPIで使う |
| 向いているもの | DB、OS | 画像、ログ、バックアップ |

## 5. 同期と削除

```bash
echo new > ~/src/n.txt
rm ~/src/a.txt
rclone sync --dry-run ~/src lab:mybucket/2026/12    # 確認だけ
rclone sync ~/src lab:mybucket/2026/12
rclone lsf -R lab:mybucket                          # a.txt が消え、n.txt が増えた
```

消えたファイルを別の場所に残すこともできます。

```bash
rm ~/src/n.txt
echo v2 > ~/src/m.txt
rclone sync ~/src lab:mybucket/2026/12 --backup-dir lab:mybucket/old
rclone lsf -R --files-only lab:mybucket
```

S3では、バケットのバージョニングを有効にすると、上書きや削除の前の内容が自動で残ります。

## 6. 署名付きURL

キーを渡さずに、1つのファイルを期限付きで公開します。

```bash
url=$(rclone link lab:mybucket/2026/12/m.txt --expire 5m)
echo "$url"
curl "$url"
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:9000/mybucket/2026/12/m.txt    # 403
```

URLに期限と署名が含まれています。期限内なら、URLを知っている人は誰でも取得できます。

## 壊して直す

間違ったキーで接続します。

```bash
rclone lsd lab: --s3-secret-access-key wrong --retries 1 --low-level-retries 1 || true
rclone lsd lab:
```

1つ目は `403` と `SignatureDoesNotMatch` で失敗します。アクセスキーIDは正しく、シークレットが違うときの典型的なエラーです。S3では、権限が足りないと `AccessDenied` になります。

## 確認問題

1. `rsync -a src dst/` と `rsync -a src/ dst/` の違いは何ですか。
2. S3をデータベースの保存領域として直接使わないのはなぜですか。
3. 署名付きURLを、間違ってチャットに貼ってしまいました。どうしますか。

<details>
<summary>答え</summary>

1. 前者は `dst/src/` ができ、後者は `src` の中身が `dst/` の直下に入る。
2. DBはファイルの一部を頻繁に低遅延で書き換えるが、オブジェクトストレージは全体を置き換える仕組みだから。
3. 期限まで誰でも使える。急ぐなら、対象のオブジェクトを消すか名前を変える、または署名に使ったキーを無効にする。期限は必要最小限にしておく。

</details>

## 片付け

```bash
sudo systemctl stop lab-s3
rclone config delete lab
sudo rm -r /srv/s3
rm -r ~/src ~/backup
```
