# 11. ユーザーと権限 (IAM)

「誰が」「何に」「何をできるか」を、Linuxのユーザー・グループ・権限・`sudo` で制御します。

## 学ぶこと

- 権限の読み方と、グループでの共有
- ACLによる個別の許可
- `sudo` で必要な操作だけを許可する方法

## AWSとの対応

| IAM | Linux |
|---|---|
| IAMユーザー、グループ | `useradd`、`groupadd` |
| ポリシー | ファイルの権限、ACL、`sudoers` |
| リソースベースのポリシー | ACL (対象のファイルに付ける) |
| ロールの引き受け | `sudo -u` (近い考え方) |
| ルートユーザー | `root` |

IAMでは明示的な拒否が常に優先されます。Linuxの権限には「拒否」の指定がなく、許可しなければできない、という形です。

## 1. ユーザーとグループを作る

```bash
sudo useradd alice
sudo groupadd dev
sudo usermod -aG dev alice
id alice
getent passwd alice
sudo passwd -S alice      # L: パスワードではログインできない
```

`usermod -aG` の `-a` を忘れると、ほかの所属グループがすべて外れます。
ログイン中のユーザーをグループに追加した場合は、入り直すまで反映されません。

## 2. 権限の読み方

```bash
touch ~/sample.txt
chmod 640 ~/sample.txt
ls -l ~/sample.txt        # -rw-r-----
```

| 数字 | 文字 | ファイル | ディレクトリ |
|---|---|---|---|
| 4 | `r` | 読む | 一覧を見る |
| 2 | `w` | 書く | 中のファイルを作る・消す |
| 1 | `x` | 実行する | 中に入る |

3桁は、所有者・グループ・その他の順です。`640` なら、所有者は読み書き、グループは読むだけ、その他は何もできません。

ファイルを消せるかどうかは、ファイル自身ではなく**ディレクトリ**の `w` で決まります。

## 3. グループで共有する

```bash
sudo install -d -m 2770 -g dev /srv/dev
ls -ld /srv/dev                       # drwxrws---
ls /srv/dev || true                   # learnerは入れない
sudo -u alice touch /srv/dev/a.txt    # aliceは作れる
sudo ls -l /srv/dev                   # グループが dev になっている
```

`2770` の先頭の `2` はSGIDです。中に作ったファイルのグループが、作った人ではなくディレクトリと同じ `dev` になります。

## 4. 1人だけ追加で許可する

```bash
sudo setfacl -m u:learner:rx /srv/dev
getfacl -p /srv/dev
ls -l /srv/dev                        # 見られる
touch /srv/dev/b.txt || true          # 書けない
ls -ld /srv/dev                       # 末尾に + が付く
```

このACLは、ディレクトリ自体への許可です。後から作られるファイルにも引き継ぐには、`d:` を付けて既定のACLを設定します。

```bash
sudo setfacl -m d:u:learner:r /srv/dev
sudo -u alice sh -c 'echo secret > /srv/dev/c.txt'
cat /srv/dev/c.txt
getfacl -p /srv/dev/c.txt
```

## 5. 操作を1つだけ許可する

`alice` に、nginxの再起動だけを許可します。

```bash
echo 'alice ALL=(root) NOPASSWD: /usr/bin/systemctl restart nginx' | sudo tee /etc/sudoers.d/alice
sudo chmod 440 /etc/sudoers.d/alice
sudo visudo -c
sudo -l -U alice
sudo -u alice sudo systemctl restart nginx && echo '再起動できた'
sudo -u alice sudo -n systemctl stop nginx || echo '停止はできない'
```

引数まで書くと、その通りの実行だけが許可されます。IAMで `Action` と `Resource` を絞るのと同じ、最小権限の考え方です。

`vim` や `less` のような、中から別のコマンドを起動できるプログラムを許可すると、実質的に全権限を渡すことになります。

実際に編集するときは `sudo visudo -f /etc/sudoers.d/alice` を使います。保存時に文法を検査するので、ミスで `sudo` が使えなくなるのを防げます。

## 6. 特別な権限

```bash
ls -l /usr/bin/passwd     # -rwsr-xr-x: SUID
ls -ld /tmp               # drwxrwxrwt: スティッキービット
umask                     # 0022
```

| 名前 | 効果 |
|---|---|
| SUID (`4000`) | 実行した人ではなく、所有者の権限で動く |
| SGID (`2000`) | ディレクトリでは、グループを引き継ぐ |
| スティッキービット (`1000`) | 自分のファイルしか消せない |

`umask` は、新しいファイルから取り除く権限です。`0022` なら、ファイルは `666` から `644`、ディレクトリは `777` から `755` になります。

## 壊して直す

ファイル自体は誰でも読めるのに、読めない例です。

```bash
sudo mkdir -p /srv/closed/pub
echo hello | sudo tee /srv/closed/pub/hello.txt
sudo chmod 644 /srv/closed/pub/hello.txt
sudo chmod 700 /srv/closed
cat /srv/closed/pub/hello.txt || true
sudo namei -l /srv/closed/pub/hello.txt
```

`namei -l` は、途中のディレクトリの権限をすべて表示します。`closed` が `drwx------` なので、learnerはそこから先に進めません。

```bash
sudo chmod 711 /srv/closed
cat /srv/closed/pub/hello.txt
```

`711` なら通り抜けるだけで、`closed` の一覧は見られません。Webサーバーが403を返すときも、この方法で途中の権限を調べます。

## 確認問題

1. 読み取り専用 (`444`) のファイルを、一般ユーザーが削除できることがあります。なぜですか。
2. `chmod 777` で「動くようになった」とき、何が問題ですか。
3. `usermod -G dev alice` と `usermod -aG dev alice` の違いは何ですか。

<details>
<summary>答え</summary>

1. 削除に必要なのは、ディレクトリの `w` と `x` だから。
2. すべてのユーザーが書き換え・削除できる。侵入されたプログラムが改ざんに使うこともできる。所有者かグループを正しく設定する。
3. 前者は追加グループを `dev` だけに置き換える。後者は今の所属に `dev` を加える。

</details>

## 片付け

```bash
sudo rm /etc/sudoers.d/alice
sudo rm -r /srv/dev /srv/closed
sudo userdel -r alice
sudo groupdel dev
sudo systemctl stop nginx
rm ~/sample.txt
```
