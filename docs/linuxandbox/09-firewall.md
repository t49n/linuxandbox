# 09. ファイアウォール (Security Group)

コンテナに届く通信を、firewalldとnftablesで制御します。

## 学ぶこと

- 許可したものだけを通す考え方
- 一時的な設定と永続的な設定の違い
- 「拒否」と「無視」の見え方の違い

## AWSとの対応

| AWS | Linux |
|---|---|
| Security Groupのインバウンドルール | `firewall-cmd --add-service` |
| 送信元CIDRの指定 | リッチルールの `source address` |
| ステートフル (戻りは自動で許可) | `ct state established,related accept` |
| Network ACLの拒否ルール | `nft` の `drop` / `reject` |

Security Groupには許可ルールしか書けず、許可していない通信は**無視** (drop) されます。firewalldの既定は**拒否** (reject) です。

## 1. 今のルールを見る

```bash
sudo systemctl start nginx
sudo firewall-cmd --state
sudo firewall-cmd --list-all
```

`services:` に `ssh` はありますが `http` はありません。

## 2. 外からの接続を試す

コンテナの中から自分自身への通信は常に許可されるので、確認には別のコンテナを使います。ホストで実行します。

```sh
podman run --rm --network lab-net linuxandbox curl -sS -m 5 -o /dev/null -w '%{http_code}\n' http://lab/
```

```text
curl: (7) Failed to connect to lab:80 ...
```

すぐに失敗します。拒否されたことが相手に伝わるためです。以降、このコマンドを「外からの確認」と呼びます。

> ホストの `localhost:8080` での確認は避けます。podmanの仕組み上、許可前でも通ることがあります。

## 3. 許可する

```bash
sudo firewall-cmd --add-service=http
sudo firewall-cmd --list-services
```

「外からの確認」を実行すると `200` が返ります。

ポート番号で許可する場合は `--add-port=8000/tcp`、一定時間だけなら `--add-service=http --timeout=60` とします。

## 4. 一時的と永続的

```bash
sudo firewall-cmd --reload
sudo firewall-cmd --list-services                  # http が消えた
sudo firewall-cmd --permanent --add-service=http
sudo firewall-cmd --list-services                  # まだない
sudo firewall-cmd --reload
sudo firewall-cmd --list-services                  # http がある
```

| 指定 | 今すぐ効く | `reload` や再起動後も残る |
|---|---|---|
| なし | はい | いいえ |
| `--permanent` | いいえ | はい |

一時的な設定で動作を確かめ、`sudo firewall-cmd --runtime-to-permanent` で保存する方法もあります。間違えてSSHを閉じても、`reload` や再起動で戻せるので安全です。

## 5. 送信元を絞る

```bash
sudo firewall-cmd --permanent --remove-service=http
sudo firewall-cmd --reload
sudo firewall-cmd --add-rich-rule='rule family="ipv4" source address="10.0.0.0/8" service name="http" accept'
sudo firewall-cmd --list-rich-rules
```

`lab-net` のアドレスが `10.` で始まる場合 (`ip -br addr` で確認)、「外からの確認」は成功します。
`source address="203.0.113.0/24"` に変えると失敗します。

```bash
sudo firewall-cmd --reload      # 一時的なルールを消す
```

## 6. 実際のルールを見る

firewalldは、カーネルのnftablesにルールを作る道具です。

```bash
sudo nft list chain inet firewalld filter_INPUT
sudo nft list chain inet firewalld filter_IN_public_allow
```

`filter_INPUT` は上から順に評価されます。

1. `ct state { established, related } accept`: 始まっている通信の続きは通す (ステートフル)
2. `iifname "lo" accept`: 自分自身への通信は通す
3. `jump filter_INPUT_dispatch`: 許可したサービスかを調べる
4. `reject`: どれにも当てはまらなければ拒否する

## 7. nftablesを直接使う

firewalldとは別のテーブルを作り、8001番を拒否して件数を数えます。

```bash
sudo systemd-run --unit=lab-web python3 -m http.server 8001 --directory /usr/share/nginx/html
sleep 1
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8001/        # 200
sudo nft add table inet lab
sudo nft 'add chain inet lab input { type filter hook input priority -10; }'
sudo nft add rule inet lab input tcp dport 8001 counter reject
curl -sS -m 3 http://127.0.0.1:8001/ || true                           # 失敗する
sudo nft list table inet lab                                            # packets が増えている
sudo nft delete table inet lab
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8001/        # 200
sudo systemctl stop lab-web
```

## 壊して直す

拒否ではなく無視に変えて、Security Groupと同じ見え方にします。

```bash
sudo firewall-cmd --permanent --set-target=DROP
sudo firewall-cmd --reload
```

「外からの確認」を実行すると、今度は5秒待たされます。

```text
curl: (28) Connection timed out after 5002 milliseconds
```

| 症状 | 考えられる原因 |
|---|---|
| すぐに失敗する | ポートで何も待ち受けていない、または拒否 (reject) |
| 時間切れになる | 無視 (drop)。AWSならSecurity Group、NACL、ルートテーブル |

```bash
sudo firewall-cmd --permanent --set-target=default
sudo firewall-cmd --reload
```

## 確認問題

1. `--permanent` を付けて許可したのに、つながりません。何を忘れていますか。
2. Security Groupで、戻りの通信用のルールを書かなくてよいのはなぜですか。
3. サーバーの中で `curl localhost` は成功し、外からは時間切れになります。どこを調べますか。

<details>
<summary>答え</summary>

1. `sudo firewall-cmd --reload`。
2. ステートフルなので、許可した通信の応答は自動で通る。NACLはステートレスなので、戻りの許可も必要。
3. サービスは動いているので、途中の遮断を疑う。Security Group、NACL、ルートテーブル、OSのファイアウォール。あわせて `ss -tln` で `127.0.0.1` だけの待ち受けになっていないかも見る (その場合は多くがすぐに失敗する)。

</details>

## 片付け

```bash
sudo firewall-cmd --reload
sudo firewall-cmd --list-services     # http がなければ初期状態
sudo systemctl stop nginx
```
