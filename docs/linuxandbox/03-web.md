# 03. nginx / Apache httpd (ALB)

Webサーバーを2つ動かし、ALBが行う「振り分け」「転送」「HTTPS終端」をnginxで再現します。

## 学ぶこと

- ホスト名とパスによる振り分け
- リバースプロキシと、502エラーの調べ方
- 証明書を使ったHTTPS

## AWSとの対応

| ALB | nginx |
|---|---|
| リスナー (80, 443) | `listen` |
| ホストヘッダーのルール | `server_name` |
| パスのルール | `location` |
| ターゲットグループへの転送 | `proxy_pass` |
| ACMの証明書 | `ssl_certificate` |

## 1. 2つのWebサーバーを起動する

nginxは80番、httpdは8080番で待ち受けます。

```bash
echo 'hello from nginx' | sudo tee /usr/share/nginx/html/hello.txt
echo 'hello from httpd' | sudo tee /var/www/html/hello.txt
sudo systemctl start nginx httpd
curl http://localhost/hello.txt
curl http://localhost:8080/hello.txt
curl -I http://localhost/hello.txt      # ヘッダーだけ見る
```

| | nginx | httpd |
|---|---|---|
| 本体の設定 | `/etc/nginx/nginx.conf` | `/etc/httpd/conf/httpd.conf` |
| 追加の設定 | `/etc/nginx/conf.d/*.conf` | `/etc/httpd/conf.d/*.conf` |
| 公開ディレクトリ | `/usr/share/nginx/html` | `/var/www/html` |
| ログ | `/var/log/nginx/` | `/var/log/httpd/` |
| 文法チェック | `sudo nginx -t` | `sudo httpd -t` |

nginxの追加設定は2か所あります。`conf.d/` には `server` ブロックごと、`default.d/` には既定の `server` の中身 (`location` など) を置きます。

## 2. ホスト名で振り分ける

```bash
sudo mkdir -p /srv/site1
echo 'this is site1' | sudo tee /srv/site1/index.html
sudo tee /etc/nginx/conf.d/site1.conf <<'EOF'
server {
    listen 80;
    listen [::]:80;
    server_name site1.test;
    root /srv/site1;
}
EOF
sudo nginx -t && sudo systemctl reload nginx
sleep 1
curl -H 'Host: site1.test' http://localhost/
curl --resolve site1.test:80:127.0.0.1 http://site1.test/
```

IPアドレスもポートも同じで、`Host` ヘッダーだけで応答が変わります。
`--resolve` は、DNSに登録せずに名前とIPアドレスの対応を指定するオプションです。

試してみよう: `listen [::]:80;` の行を消して `reload` し、もう一度1つ目の `curl` を実行する。`localhost` がIPv6の `::1` に解決されると、IPv6で待ち受けている既定のページが返る。

## 3. パスで転送する (リバースプロキシ)

```bash
sudo tee /etc/nginx/default.d/proxy.conf <<'EOF'
location /app/ {
    proxy_pass http://127.0.0.1:8080/;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
}
EOF
sudo nginx -t && sudo systemctl reload nginx
sleep 1
curl http://localhost/app/hello.txt
sudo tail -n 1 /var/log/nginx/access.log
sudo tail -n 1 /var/log/httpd/access_log
```

nginxのログは `/app/hello.txt`、httpdのログは `/hello.txt` です。`proxy_pass` の末尾に `/` があると、`location` に一致した部分が置き換わるためです。

httpdから見た接続元は、いつも `127.0.0.1` (nginx) になります。本当の接続元を伝えるのが `X-Forwarded-For` で、ALBも同じヘッダーを付けます。

## 4. HTTPSにする

自己署名証明書を作り、nginxで暗号化を終端します。

```bash
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 30 \
  -subj /CN=lab.test -addext subjectAltName=DNS:lab.test \
  -keyout /etc/nginx/lab.key -out /etc/nginx/lab.crt
sudo tee /etc/nginx/conf.d/tls.conf <<'EOF'
server {
    listen 443 ssl;
    server_name lab.test;
    ssl_certificate     /etc/nginx/lab.crt;
    ssl_certificate_key /etc/nginx/lab.key;
    root /usr/share/nginx/html;
}
EOF
sudo nginx -t && sudo systemctl reload nginx
sleep 1
curl --resolve lab.test:443:127.0.0.1 https://lab.test/hello.txt || true
curl --cacert /etc/nginx/lab.crt --resolve lab.test:443:127.0.0.1 https://lab.test/hello.txt
```

1回目は `self-signed certificate` で失敗します。信頼できる認証局の署名がないためです。2回目は、この証明書を信頼すると明示したので成功します。

証明書の期限は次で確認できます。期限切れの調査でよく使います。

```bash
openssl s_client -connect localhost:443 -servername lab.test </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -dates
```

## 壊して直す

転送先を止めて、502エラーを起こします。

```bash
sudo systemctl stop httpd
curl -s -o /dev/null -w '%{http_code}\n' http://localhost/app/hello.txt    # 502
sudo tail -n 1 /var/log/nginx/error.log
```

```text
connect() failed (111: Connection refused) while connecting to upstream, ... upstream: "http://127.0.0.1:8080/hello.txt"
```

`upstream` は転送先のことです。nginxは正常で、その先につながらないとわかります。

```bash
sudo systemctl start httpd
curl http://localhost/app/hello.txt
```

| コード | 意味 | 最初に見るところ |
|---|---|---|
| 404 | ファイルやルールがない | `root`、`location`、転送先のパス |
| 502 | 転送先に接続できない、応答が不正 | 転送先のサービスは起動しているか |
| 503 | 使える転送先がない | ヘルスチェック |
| 504 | 転送先の応答が遅い | 転送先の負荷、タイムアウト値 |

## 確認問題

1. 1台のnginxで、IPアドレス1つのまま複数のサイトを公開できるのはなぜですか。
2. 転送先のアプリでアクセス元IPを記録したら、全部同じになりました。なぜですか。
3. `systemctl reload nginx` の前に `nginx -t` を実行するのはなぜですか。

<details>
<summary>答え</summary>

1. `Host` ヘッダーと `server_name` を照合して、使う `server` を選ぶから。
2. 直接の接続元がリバースプロキシになるから。`X-Forwarded-For` を記録する。ただしクライアントが偽装できるので、信頼できるプロキシが付けた値だけを使う。
3. 文法ミスに先に気づけるから。`restart` の場合は、壊れた設定のまま止まってしまう。

</details>

## 片付け

```bash
sudo rm -r /etc/nginx/conf.d/site1.conf /etc/nginx/conf.d/tls.conf /etc/nginx/default.d/proxy.conf \
  /etc/nginx/lab.key /etc/nginx/lab.crt /srv/site1
sudo systemctl stop nginx httpd
```

`hello.txt` は次の [04. HAProxy](04-haproxy.md) で使うので残します。
