# 08. DNS (Route 53)

名前からIPアドレスを調べる側と、答えを返す側の両方を体験します。

## 学ぶこと

- `dig` の結果の読み方
- 主なレコードの種類と、自分のゾーンの作り方
- TTLとシリアル番号

## AWSとの対応

| Route 53 | BIND |
|---|---|
| ホストゾーン | ゾーンファイル |
| レコード | ゾーンファイルの1行 |
| VPCのDNSリゾルバー | `/etc/resolv.conf` の `nameserver` |
| エイリアスレコード | 標準のDNSにはない、Route 53独自の機能 |

## 1. 名前を調べる

```bash
dig example.com +short
dig example.com MX +short
dig example.com
cat /etc/resolv.conf
```

`dig` の出力で見るところ:

| 部分 | 意味 |
|---|---|
| `status: NOERROR` | 正常。答えが0件のこともある |
| `status: NXDOMAIN` | その名前は存在しない |
| `status: SERVFAIL` | DNSサーバー側で失敗した |
| `ANSWER SECTION` の数字 | TTL。残り何秒キャッシュしてよいか |
| `SERVER` | 答えたDNSサーバー |

## 2. 自分のゾーンを作る

```bash
sudo tee /var/named/lab.test.zone <<'EOF'
$TTL 300
@    IN SOA ns.lab.test. admin.lab.test. (1 3600 600 86400 300)
     IN NS  ns.lab.test.
     IN MX  10 mail.lab.test.
     IN TXT "v=spf1 -all"
ns   IN A   127.0.0.1
www  IN A   192.0.2.10
www  IN A   192.0.2.11
mail IN A   192.0.2.20
app  IN CNAME www
EOF
sudo cp -p /etc/named.conf /etc/named.conf.orig
sudo tee -a /etc/named.conf <<'EOF'
zone "lab.test" IN { type primary; file "lab.test.zone"; };
EOF
sudo named-checkconf
sudo named-checkzone lab.test /var/named/lab.test.zone
sudo systemctl restart named
```

- 名前の末尾の `.` は「ここで終わり」の意味です。忘れると `ns.lab.test.lab.test` のように、後ろにゾーン名が付きます。
- `@` はゾーン名 (`lab.test.`) です。
- `192.0.2.0/24` は説明用のアドレスで、実際の機器にはつながりません。

## 3. 自分のDNSサーバーに聞く

```bash
dig @127.0.0.1 www.lab.test +short
dig @127.0.0.1 app.lab.test +short
dig @127.0.0.1 lab.test MX +short
dig @127.0.0.1 lab.test TXT +short
dig @127.0.0.1 www.lab.test | grep 'flags: qr'
```

| 種類 | 内容 |
|---|---|
| A / AAAA | IPv4 / IPv6アドレス |
| CNAME | 別名。別の名前を指す |
| MX | メールの配送先と優先度 |
| TXT | 文字列。送信元の証明やドメイン所有の確認に使う |
| NS / SOA | ゾーンを担当するサーバー / 管理情報 |

`www` は2つのIPを返します。最後の `flags` に `aa` があれば、キャッシュではなくゾーンを持つサーバー本人の答えです。

## 4. レコードを変更する

変更したら、SOAのシリアル番号 (かっこの中の最初の数字) を増やします。

```bash
sudo sed -i -e 's/192\.0\.2\.20/192.0.2.21/' -e 's/(1 3600/(2 3600/' /var/named/lab.test.zone
sudo named-checkzone lab.test /var/named/lab.test.zone
sudo rndc reload lab.test
sleep 1
dig @127.0.0.1 mail.lab.test +short     # 192.0.2.21
```

セカンダリサーバーは、シリアル番号が増えたときだけ新しい内容を取りに来ます。Route 53では意識する必要がありません。

利用者側には古い答えが最大でTTLの間残ります。サーバーの移行前にはTTLを短くし、古いTTLの時間が過ぎてから切り替えます。

## 5. `/etc/hosts` とDNSの順番

```bash
echo '192.0.2.99 www.lab.test' | sudo tee -a /etc/hosts
getent hosts www.lab.test              # 192.0.2.99
dig @127.0.0.1 www.lab.test +short     # 192.0.2.10 と .11
grep '^hosts' /etc/nsswitch.conf
```

多くのアプリは `getent` と同じ順番で、先に `/etc/hosts` を見ます。`dig` はDNSだけに聞きます。
「`dig` では正しいのにアプリだけ違う場所につながる」ときは、`/etc/hosts` を確認します。

## 壊して直す

すでにAレコードがある名前に、CNAMEを追加します。

```bash
echo 'www IN CNAME app' | sudo tee -a /var/named/lab.test.zone
sudo named-checkzone lab.test /var/named/lab.test.zone || true
```

```text
www.lab.test: CNAME and other data
```

CNAMEは、同じ名前のほかのレコードと一緒に置けません。ゾーンの頂点 (`lab.test`) には必ずSOAとNSがあるので、CNAMEを置けないのも同じ理由です。Route 53のエイリアスレコードは、この制限を避けるためにあります。

```bash
sudo sed -i '/^www IN CNAME app$/d' /var/named/lab.test.zone
sudo named-checkzone lab.test /var/named/lab.test.zone
dig @127.0.0.1 none.lab.test | grep status    # NXDOMAIN
```

## 確認問題

1. TTLが86400のレコードを変更しました。すべての利用者に反映されるまで、最大でどのくらいかかりますか。
2. `example.com` 自体をALBに向けたいとき、CNAMEを使えないのはなぜですか。
3. `NXDOMAIN` と `SERVFAIL` では、調べる場所がどう違いますか。

<details>
<summary>答え</summary>

1. 約1日 (86400秒)。変更直前にキャッシュされた場合にそうなる。
2. ゾーンの頂点にはSOAとNSがあり、CNAMEと共存できないから。Route 53ならエイリアスを使う。
3. `NXDOMAIN` は名前の打ち間違いやレコードの登録漏れ。`SERVFAIL` はDNSサーバーの設定やゾーンの読み込み、委任、DNSSECの問題。

</details>

## 片付け

```bash
sudo systemctl stop named
sudo mv /etc/named.conf.orig /etc/named.conf
sudo rm /var/named/lab.test.zone
sudo sh -c "grep -v 'www.lab.test' /etc/hosts > /tmp/hosts.new; cat /tmp/hosts.new > /etc/hosts; rm /tmp/hosts.new"
```

`/etc/hosts` はpodmanがマウントしているファイルなので、`sed -i` での置き換えはできません。中身だけを書き戻しています。
