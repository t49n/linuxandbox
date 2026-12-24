# 01. サービス管理 (EC2: systemd)

サーバーの中で動くプログラムを、起動・監視・自動復旧させる仕組みです。以降のすべてのテーマで使います。

## 学ぶこと

- 「今動いているか」と「次回も自動で起動するか」の違い
- ログから起動失敗の原因を見つける方法
- 自分のプログラムをサービスにする方法

## AWSとの対応

| AWS | Linux |
|---|---|
| ユーザーデータでサービスを起動する | `systemctl enable --now` |
| Auto Scalingが異常なインスタンスを置き換える | `Restart=` による再起動 (同じサーバー内のプロセスだけ) |
| ステータスチェック | `systemctl status` |

## 1. 起動と自動起動は別のもの

```bash
systemctl is-active nginx || true     # inactive: 今は動いていない
systemctl is-enabled nginx || true    # disabled: 次回も起動しない
sudo systemctl start nginx
systemctl is-active nginx             # active になる
systemctl is-enabled nginx || true    # disabled のまま
sudo systemctl enable nginx
systemctl is-enabled nginx            # enabled
```

`start` は今だけ、`enable` は次回の起動時からの設定です。両方まとめるなら `enable --now` を使います。
EC2で「再起動したらサービスが止まっていた」という事故の多くは、`enable` 忘れです。

## 2. 状態の読み方

```bash
systemctl status nginx --no-pager
```

| 行 | 見るところ |
|---|---|
| `Loaded` | 設定ファイルの場所と、`enabled` / `disabled` |
| `Active` | `active (running)`、`inactive (dead)`、`failed` など |
| `Main PID` | 親プロセスの番号 |
| `CGroup` | このサービスに属する全プロセス |
| 末尾 | 直近のログ |

設定ファイル (ユニット) の中身は次で見られます。

```bash
systemctl cat nginx --no-pager
```

## 3. 落ちたら自動で再起動させる

パッケージが置いた `/usr/lib/systemd/system/` のファイルは直接編集しません。更新で上書きされるためです。
`/etc/systemd/system/<サービス名>.d/` に差分だけを置きます (ドロップイン)。

```bash
sudo mkdir -p /etc/systemd/system/nginx.service.d
sudo tee /etc/systemd/system/nginx.service.d/restart.conf <<'EOF'
[Service]
Restart=on-failure
RestartSec=2
EOF
sudo systemctl daemon-reload       # ユニットを変えたら必ず実行
sudo systemctl restart nginx
```

強制終了させて、復活するか確かめます。

```bash
systemctl show nginx -p MainPID -p NRestarts
sudo kill -9 "$(systemctl show nginx -p MainPID --value)"
sleep 4
systemctl show nginx -p MainPID -p NRestarts    # PIDが変わり、NRestarts=1
```

## 4. 自分のサービスを作る

```bash
sudo mkdir -p /srv/myapp
echo 'hello from myapp' | sudo tee /srv/myapp/index.html
sudo tee /etc/systemd/system/myapp.service <<'EOF'
[Unit]
Description=My first app
After=network.target

[Service]
User=learner
WorkingDirectory=/srv/myapp
ExecStart=/usr/bin/python3 -m http.server 8001
Restart=always

[Install]
WantedBy=multi-user.target
EOF
systemd-analyze verify /etc/systemd/system/myapp.service    # 何も出なければOK
sudo systemctl daemon-reload
sudo systemctl enable --now myapp
sleep 1
curl http://localhost:8001/
```

- `User=`: rootではなく一般ユーザーで動かす。侵入されたときの被害を小さくするため
- `ExecStart=`: 絶対パスで書く。シェルを通らないので `|` や `>` は使えない
- `WantedBy=multi-user.target`: `enable` したとき、通常起動の一部として組み込まれる

## 壊して直す

nginxに壊れた設定を置いて再起動します。

```bash
echo 'bad' | sudo tee /etc/nginx/default.d/bad.conf
sudo systemctl restart nginx || true
sudo journalctl -u nginx -n 10 --no-pager
```

```text
nginx: [emerg] unexpected end of file, expecting ";" or "}" in /etc/nginx/default.d/bad.conf:2
```

ファイル名と行番号まで出ています。`restart` は止めてから起動するので、設定が壊れているとサービスは止まったままになります。
先に `nginx -t` で検査すれば防げます。直して起動し直します。

```bash
sudo rm /etc/nginx/default.d/bad.conf
sudo nginx -t
sudo systemctl reset-failed nginx
sudo systemctl start nginx
systemctl is-active nginx
```

## 確認問題

1. `enable` だけ実行して `start` しなかった場合、サービスは今動いていますか。
2. `restart` と `reload` は何が違いますか。
3. ユニットファイルを書き換えたのに反映されません。何を忘れていますか。

<details>
<summary>答え</summary>

1. 動いていない。次回の起動時から動く。
2. `restart` はプロセスを止めて起動し直す。`reload` は動かしたまま設定だけ読み直すので、接続が切れにくい。`reload` に対応しないサービスもある。
3. `sudo systemctl daemon-reload` と、そのあとのサービスの `restart`。

</details>

## 片付け

```bash
sudo systemctl disable --now myapp nginx
sudo rm -r /etc/systemd/system/myapp.service /etc/systemd/system/nginx.service.d /srv/myapp
sudo systemctl daemon-reload
```
