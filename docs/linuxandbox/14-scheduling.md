# 14. 定期実行 (Lambda)

決まった時刻に処理を動かす方法を、systemd timerとcronで比べます。

## 学ぶこと

- タイマーとサービスの関係
- 二重起動の防止、時間とメモリの制限
- cronでよくある失敗

## AWSとの対応

| AWS | Linux |
|---|---|
| EventBridgeのスケジュール | `.timer` の `OnCalendar`、`crontab` |
| Lambda関数 | `Type=oneshot` のサービス |
| タイムアウト | `TimeoutStartSec`、`RuntimeMaxSec` |
| メモリの設定 | `MemoryMax` |
| CloudWatch Logs | `journalctl -u` |

Lambdaは必要なときだけ実行環境が用意されます。Linuxではサーバーが動き続けている必要があり、サーバーが止まっていれば処理も動きません。

## 1. スクリプトを作る

```bash
sudo tee /usr/local/bin/report.sh <<'EOF'
#!/bin/bash
set -euo pipefail
echo "start $(date '+%F %T')"
sleep "${1:-0}"
echo "done"
EOF
sudo chmod +x /usr/local/bin/report.sh
report.sh
```

`set -euo pipefail` は、途中の失敗や未定義の変数に気づかず進むのを防ぎます。

## 2. systemd timerで動かす

「何をするか」 (`.service`) と「いつするか」 (`.timer`) を分けて書きます。

```bash
sudo tee /etc/systemd/system/report.service <<'EOF'
[Unit]
Description=Sample report

[Service]
Type=oneshot
User=learner
ExecStart=/usr/local/bin/report.sh
TimeoutStartSec=30
MemoryMax=100M
EOF
sudo tee /etc/systemd/system/report.timer <<'EOF'
[Unit]
Description=Run report every minute

[Timer]
OnCalendar=*-*-* *:*:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload
sudo systemctl start report.service          # まず手動で確かめる
sudo journalctl -u report -n 10 --no-pager
sudo systemctl enable --now report.timer
systemctl list-timers report.timer --no-pager
```

- 有効にするのは `.timer` のほうです。
- `Persistent=true` は、止まっていた間に逃した実行を、起動後に1回行います。
- 既定では、最大1分ほど遅れることがあります。正確さが必要なら `AccuracySec=1s` を足します。

## 3. 時刻の指定を確かめる

```bash
systemd-analyze calendar 'Mon..Fri 09:00' --iterations=2
systemd-analyze calendar '*:0/15' --iterations=3
```

| 意味 | systemd | cron |
|---|---|---|
| 毎分 | `*:*` | `* * * * *` |
| 15分ごと | `*:0/15` | `*/15 * * * *` |
| 毎日3:00 | `03:00` | `0 3 * * *` |
| 平日9:00 | `Mon..Fri 09:00` | `0 9 * * 1-5` |

このコンテナはUTCなので、日本時間の9:00は `00:00` です。EventBridgeのルールもUTCが基準です。

## 4. 二重起動を防ぐ

前の処理が終わらないうちに次が始まると、データが壊れることがあります。`flock` で防ぎます。

```bash
flock -n /tmp/report.lock report.sh 3 &
sleep 1
flock -n /tmp/report.lock report.sh || echo 'すでに実行中'
wait
```

systemdのサービスは、同じ名前のものが動いている間は重ねて起動しません。cronでは `flock` が必要です。

## 5. 時間とメモリを制限する

`systemd-run` を使うと、設定ファイルを作らずに試せます。

```bash
sudo systemd-run --wait --pipe -p RuntimeMaxSec=2 sleep 10 || true
sudo systemd-run --wait --pipe -p MemoryMax=20M -p MemorySwapMax=0 \
  python3 -c 'x = "a" * 10**8' || true
```

1つ目は `result: timeout`、2つ目は `result: oom-kill` で終わります。Lambdaの `Task timed out` と `Runtime.OutOfMemory` に相当します。

## 6. cronで動かす

```bash
echo '* * * * * /usr/local/bin/report.sh >> $HOME/cron.log 2>&1' | crontab -
crontab -l
```

1分ほど待ってから確認します。

```bash
sleep 61
cat ~/cron.log
```

| | systemd timer | cron |
|---|---|---|
| 書く量 | 多い | 1行 |
| ログ | `journalctl` に残る | 自分で保存する |
| 逃した実行 | `Persistent=true` で補える | 実行されない |
| 制限 | 時間、メモリなど | なし |

`crontab -r` は確認なしで全部消します。`-e` (編集) と打ち間違えやすいので注意してください。

## 壊して直す

手動では動くのに、定期実行では動かない例です。`~/bin` は、自分のシェルでは検索先に入っていても、サービスでは入りません。

```bash
mkdir -p ~/bin
printf '#!/bin/bash\necho hello\n' > ~/bin/mytool
chmod +x ~/bin/mytool
export PATH="$HOME/bin:$PATH"
mytool                                                              # 動く
sudo systemd-run --wait --pipe -p User=learner bash -c 'mytool' || true   # command not found
sudo systemd-run --wait --pipe -p User=learner bash -c 'echo $PATH'
sudo systemd-run --wait --pipe -p User=learner /home/learner/bin/mytool    # 絶対パスなら動く
```

cronも同じで、環境変数はログイン時と異なります。スクリプトの中では、コマンドもファイルも絶対パスで書くのが安全です。

## 確認問題

1. `report.timer` を `enable` しましたが、`--now` を付け忘れました。次の1分に動きますか。
2. 5分ごとの処理が、ときどき7分かかります。cronでは何が起きますか。
3. 自分の端末では動くスクリプトが、cronで失敗します。最初に何を確認しますか。

<details>
<summary>答え</summary>

1. 動かない。次に起動したときから有効になる。今すぐなら `start` も必要。
2. 前の処理が終わる前に次が始まり、重なる。`flock` で防ぐ。
3. 出力をファイルに残してエラーを見る。多くは `PATH`、カレントディレクトリ、環境変数の違い。

</details>

## 片付け

```bash
crontab -r
sudo systemctl disable --now report.timer
sudo rm /etc/systemd/system/report.service /etc/systemd/system/report.timer /usr/local/bin/report.sh
sudo systemctl daemon-reload
rm -f ~/cron.log ~/bin/mytool /tmp/report.lock
```
