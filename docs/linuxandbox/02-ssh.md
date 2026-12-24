# 02. SSH (EC2)

EC2へのログインに使うSSHを、鍵の作成からサーバー側の設定まで扱います。

## 学ぶこと

- 公開鍵認証の仕組みと、鍵の置き場所
- `sshd` の設定を安全に変更する手順
- ポートフォワーディングで内側のサービスに接続する方法

## AWSとの対応

| AWS | Linux |
|---|---|
| キーペア | `ssh-keygen` で作る秘密鍵と公開鍵 |
| 起動時にキーペアを指定する | `~/.ssh/authorized_keys` に公開鍵が書かれる |
| 踏み台サーバー経由でRDSに接続する | `ssh -L` |

## 1. 鍵を作って登録する

ホストで実行します。最後の `ssh-copy-id` だけ、パスワード (`learner`) を聞かれます。

```sh
ssh-keygen -t ed25519 -f ~/.ssh/linuxandbox -N ''
ssh-copy-id -i ~/.ssh/linuxandbox.pub -p 2222 learner@localhost
ssh -i ~/.ssh/linuxandbox -p 2222 learner@localhost
```

| ファイル | 置き場所 | 扱い |
|---|---|---|
| `linuxandbox` | ホスト | 秘密鍵。外に出さない |
| `linuxandbox.pub` | コンテナの `~/.ssh/authorized_keys` | 公開鍵。渡してよい |

`-N ''` はパスフレーズなしの指定です。学習用なので省略していますが、実際の鍵には付けます。

## 2. 接続設定に名前を付ける

ホストの `~/.ssh/config` に追記すると、`ssh lab` だけで接続できます。

```text
Host lab
  HostName localhost
  Port 2222
  User learner
  IdentityFile ~/.ssh/linuxandbox
```

接続できないときは `ssh -v lab` で、どの鍵を試してどこで失敗したかを見ます。

## 3. サーバー側の設定を確認する

ここからはコンテナの中で実行します。

```bash
sudo sshd -T | grep -Ei '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication) '
```

`sshd -T` は、すべての設定ファイルを読み終えた後の実際の値を表示します。
`sshd_config` は先頭近くで `/etc/ssh/sshd_config.d/*.conf` を読み込み、**同じ項目は最初に見つかった値が使われます**。
本体の `sshd_config` を書き換えても効かないときは、`sshd_config.d` を疑います。

## 4. パスワード認証を禁止する

> 先に手順1で、鍵でログインできることを確認してください。もし入れなくなっても、`make bash` はSSHを使わないので復旧できます。

```bash
echo 'PasswordAuthentication no' | sudo tee /etc/ssh/sshd_config.d/00-lab.conf
sudo sshd -t && sudo systemctl reload sshd
sudo sshd -T | grep -i '^passwordauthentication'
```

ホストから、鍵を使わない接続を試すと拒否されます。

```sh
ssh -p 2222 -o PubkeyAuthentication=no learner@localhost
```

```text
learner@localhost: Permission denied (publickey,gssapi-keyex,gssapi-with-mic).
```

かっこの中はサーバーが受け付ける認証方式です。`password` が消えています。

実務では、設定変更中に今のSSH接続を閉じず、**別の端末から入れることを確認してから**閉じます。

## 5. ポートフォワーディング

コンテナのPostgreSQL (5432番) は `localhost` だけで待ち受けていて、ホストに公開もしていません。SSHを通すと接続できます。
先に [05. PostgreSQL](05-postgresql.md) の手順3まで進めておきます。

```sh
ssh -i ~/.ssh/linuxandbox -p 2222 -N -L 15432:localhost:5432 learner@localhost
```

つないだまま別の端末で、ホストの `localhost:15432` に接続するとコンテナのPostgreSQLに届きます。終了は `Ctrl+C` です。
`-L` の `localhost:5432` は、SSH接続先 (コンテナ) から見た宛先です。
踏み台経由のRDS接続では、ここにRDSのエンドポイントを書きます。

## 壊して直す

鍵は正しいのにログインできない、典型的な例です。コンテナの中だけで試します。

```bash
ssh-keygen -q -t ed25519 -f ~/.ssh/test -N ''
cat ~/.ssh/test.pub >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
ssh -n -i ~/.ssh/test -o BatchMode=yes -o StrictHostKeyChecking=accept-new learner@localhost hostname
chmod 777 ~/.ssh
ssh -n -i ~/.ssh/test -o BatchMode=yes learner@localhost hostname || true
sudo journalctl -u sshd -n 5 --no-pager
```

```text
Authentication refused: bad ownership or modes for directory /home/learner/.ssh
```

クライアントには `Permission denied` としか出ません。理由はサーバーのログにあります。
ほかの人が書き込める場所の `authorized_keys` は、`sshd` が信用しないためです。

```bash
chmod 700 ~/.ssh
ssh -n -i ~/.ssh/test -o BatchMode=yes learner@localhost hostname    # 直った
```

次に、設定の文法ミスを検査で見つけます。

```bash
echo 'Foo bar' | sudo tee /etc/ssh/sshd_config.d/01-bad.conf
sudo sshd -t || true
sudo rm /etc/ssh/sshd_config.d/01-bad.conf
sudo sshd -t
```

文法ミスを残したまま `reload` すると `sshd` が停止し、新しいSSH接続ができなくなります。`sshd -t &&` を付けるのはこのためです。

## 確認問題

1. サーバーに置くのは、秘密鍵と公開鍵のどちらですか。
2. `Permission denied (publickey)` と `Connection refused` では、疑う場所がどう違いますか。
3. `ssh -L 15432:db.internal:5432 bastion` の `db.internal` は、どのマシンが名前解決しますか。

<details>
<summary>答え</summary>

1. 公開鍵。秘密鍵は手元から動かさない。
2. 前者は `sshd` まで届いていて認証で失敗している (ユーザー名、鍵、権限)。後者は `sshd` が待ち受けていないか、拒否されている (サービス停止、ポート番号)。応答なしで時間切れになる場合は、Security Groupなど経路上の遮断を疑う。
3. 接続先の `bastion`。

</details>

## 片付け

```bash
sudo rm -f /etc/ssh/sshd_config.d/00-lab.conf
sudo sshd -t && sudo systemctl reload sshd
sed -i "\|$(cat ~/.ssh/test.pub)|d" ~/.ssh/authorized_keys
rm ~/.ssh/test ~/.ssh/test.pub
```
