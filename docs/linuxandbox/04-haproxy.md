# 04. HAProxy (ALB / ELB)

ロードバランサー専用のソフトウェアで、負荷分散とヘルスチェックを観察します。

## 学ぶこと

- 複数のサーバーへの振り分けと、重み付け
- ヘルスチェックで切り離し・復帰する流れ
- スティッキーセッション

## AWSとの対応

| ALB | HAProxy |
|---|---|
| リスナー | `frontend` |
| ターゲットグループ | `backend` |
| ターゲット | `server` |
| ヘルスチェック | `option httpchk` と `check` |
| 加重ルーティング | `weight` |
| スティッキーセッション | `cookie` |

## 準備

```bash
echo 'hello from nginx' | sudo tee /usr/share/nginx/html/hello.txt
echo 'hello from httpd' | sudo tee /var/www/html/hello.txt
sudo systemctl start nginx httpd
```

## 1. 2台に振り分ける

8000番で受けて、nginx (80番) とhttpd (8080番) に交互に渡します。8404番は状態を見るための画面です。

```bash
sudo tee /etc/haproxy/conf.d/lab.cfg <<'EOF'
frontend lab_front
    mode http
    bind *:8000
    default_backend lab_back

backend lab_back
    mode http
    balance roundrobin
    option httpchk GET /hello.txt
    server web1 127.0.0.1:80 check
    server web2 127.0.0.1:8080 check

frontend lab_stats
    mode http
    bind 127.0.0.1:8404
    stats enable
    stats uri /stats
EOF
sudo haproxy -c -f /etc/haproxy/haproxy.cfg -f /etc/haproxy/conf.d && echo OK
sudo systemctl restart haproxy
sleep 1
for i in 1 2 3 4; do curl -s http://localhost:8000/hello.txt; done
```

```text
hello from nginx
hello from httpd
hello from nginx
hello from httpd
```

`balance` を `leastconn` にすると、接続数が最も少ないサーバーを選びます。処理時間にばらつきがある場合に向きます。

## 2. サーバーの状態を見る

```bash
lbstat() { curl -s 'http://localhost:8404/stats;csv' | grep '^lab_back' | cut -d, -f1,2,18,19; }
lbstat      # バックエンド名, サーバー名, 状態, 重み
```

既定の設定ファイルに見本の `app` や `static` もあるため、`lab_back` だけに絞っています。見本の転送先は存在しないので、ログに出る `app/app1 is DOWN` は無視してかまいません。

## 3. 障害時の切り離しを観察する

```bash
sudo systemctl stop httpd
sleep 8
lbstat      # web2 が DOWN
for i in 1 2 3 4; do curl -s http://localhost:8000/hello.txt; done    # すべてnginx
sudo journalctl -u haproxy -n 20 --no-pager | grep lab_back
```

既定では2秒ごとに検査し、3回続けて失敗すると切り離し、2回続けて成功すると戻します。
値は `check inter 5s fall 2 rise 3` のように変えられます。ALBの「間隔」「非正常のしきい値」「正常のしきい値」と同じ考え方です。

```bash
sudo systemctl start httpd
sleep 6
lbstat      # web2 が UP に戻る
```

## 4. 重みを付ける

新しいバージョンに少しだけ流す、カナリアリリースの考え方です。

```bash
sudo sed -i -e '/server web1/s/$/ weight 3/' -e '/server web2/s/$/ weight 1/' /etc/haproxy/conf.d/lab.cfg
sudo haproxy -c -f /etc/haproxy/haproxy.cfg -f /etc/haproxy/conf.d && sudo systemctl reload haproxy
sleep 1
for i in 1 2 3 4 5 6 7 8; do curl -s http://localhost:8000/hello.txt; done | sort | uniq -c
```

```text
      2 hello from httpd
      6 hello from nginx
```

## 5. 同じ利用者を同じサーバーに送る

Cookieに担当サーバーを記録します。

```bash
sudo sed -i -e '/balance roundrobin/a\    cookie SRV insert indirect nocache' \
  -e '/server web1/s/$/ cookie web1/' -e '/server web2/s/$/ cookie web2/' /etc/haproxy/conf.d/lab.cfg
sudo haproxy -c -f /etc/haproxy/haproxy.cfg -f /etc/haproxy/conf.d && sudo systemctl reload haproxy
sleep 1
curl -s -D - -o /dev/null http://localhost:8000/hello.txt | grep -i set-cookie
for i in 1 2 3 4; do curl -s -c ~/cookie.txt -b ~/cookie.txt http://localhost:8000/hello.txt; done
```

Cookieを送り返すと、毎回同じサーバーが応答します。
ただし担当サーバーが落ちると、そこにあったログイン情報は失われます。セッションを [Redis](07-redis.md) などサーバーの外に置けば、この機能に頼らずに済みます。

## 壊して直す

サーバーは動いているのに503になる例です。

```bash
sudo mv /usr/share/nginx/html/hello.txt /usr/share/nginx/html/hello.bak
sudo mv /var/www/html/hello.txt /var/www/html/hello.bak
sleep 8
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8000/    # 503
systemctl is-active nginx httpd                                    # どちらも active
sudo journalctl -u haproxy -n 20 --no-pager | grep 'lab_back/'
```

```text
Server lab_back/web1 is DOWN, reason: Layer7 wrong status, code: 404, info: "Not Found"
```

ヘルスチェック用のページがなくなり、404が返ったので異常と判断されました。
ALBで「アプリは動いているのにターゲットがunhealthy」になるときも、まずヘルスチェックのパスを確認します。

```bash
sudo mv /usr/share/nginx/html/hello.bak /usr/share/nginx/html/hello.txt
sudo mv /var/www/html/hello.bak /var/www/html/hello.txt
sleep 6
curl http://localhost:8000/hello.txt
```

## 確認問題

1. サーバーが落ちた直後、切り離されるまでの間のリクエストはどうなりますか。
2. ヘルスチェックのページで、データベースへの接続まで確認するのは良いことですか。
3. 502と503は、ロードバランサーの視点でどう違いますか。

<details>
<summary>答え</summary>

1. 落ちたサーバーに割り当てられることがある。HAProxyは既定の設定に `option redispatch` と `retries 3` があるので、接続できなければ別のサーバーでやり直す。
2. 場合による。DBが落ちると全サーバーが同時に切り離され、DBを使わないページまで見えなくなる。
3. 502は転送を試みたが、正しい応答を得られなかった。503は転送できるサーバーが1台もない。

</details>

## 片付け

```bash
sudo systemctl stop haproxy nginx httpd
sudo rm /etc/haproxy/conf.d/lab.cfg
rm -f ~/cookie.txt
```
