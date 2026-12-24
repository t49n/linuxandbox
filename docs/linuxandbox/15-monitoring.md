# 15. 監視とログ (CloudWatch)

「サーバーが重い」と言われたときに、何をどの順番で見るかを練習します。

## 学ぶこと

- CPU、メモリ、ディスクの状態の読み方
- `journalctl` でのログの絞り込み
- ログのローテーション

## AWSとの対応

| CloudWatch | Linux |
|---|---|
| CPUUtilization | `top`、`sar -u` |
| メモリ使用率 (エージェントが必要) | `free` |
| ディスクのIOPS、待ち時間 | `iostat -x` |
| Logs、フィルターパターン | `journalctl`、`grep` |
| ロググループの保持期間 | `logrotate` |

EC2の標準メトリクスに、メモリとディスクの使用率はありません。OSの中を見ないとわからないためで、CloudWatchエージェントを入れて送ります。

> コンテナの中でも、CPUやメモリの値にはホスト全体のものが含まれます。

## 1. 全体を見る

```bash
uptime
nproc
free -h
vmstat 1 3
```

- `load average`: 実行中、または待っている処理の数の平均 (1分、5分、15分)。`nproc` の数を大きく超えていれば混雑している
- `free` の `available`: 新しく使えるメモリの目安。`free` の列が小さくても、キャッシュに使われているだけなら問題ない

`vmstat` の主な列 (1行目は起動後の平均なので、2行目以降を見ます):

| 列 | 意味 | 大きいとき |
|---|---|---|
| `r` | CPU待ちの処理 | CPU不足 |
| `b` | I/O待ちの処理 | ディスクが遅い |
| `si` / `so` | スワップの読み書き | メモリ不足 |
| `us` / `sy` | アプリ / カーネルのCPU時間 | |
| `wa` | I/O待ちの時間 | ディスクが遅い |
| `st` | ほかの仮想マシンに取られた時間 | T系インスタンスのクレジット切れなど |

## 2. 原因のプロセスを探す

わざとCPUを使う処理を動かします。

```bash
timeout 20 yes > /dev/null &
sleep 2
top -b -n 1 | head -n 12
ps -eo pid,user,%cpu,%mem,etime,cmd --sort=-%cpu | head -n 5
kill %1
```

対話画面の `top` では、`P` でCPU順、`M` でメモリ順、`q` で終了です。`htop` も使えます。

サービスごとの使用量は次で見られます。

```bash
systemd-cgtop -b -n 1 --depth=2 | head -n 10
```

## 3. ディスクを見る

```bash
dd if=/dev/zero of=~/io.tmp bs=1M count=300 oflag=direct status=none &
iostat -xz 1 3
wait
rm ~/io.tmp
```

`r_await` / `w_await` は1回の読み書きにかかった時間 (ミリ秒)、`%util` は使用中だった時間の割合です。

## 4. 過去の状態を見る

`sar` は、10分ごとに記録された値を後から見られます。

```bash
systemctl list-timers 'sysstat*' --no-pager
sudo /usr/lib64/sa/sa1 1 1      # 待たずに1回記録する
sudo /usr/lib64/sa/sa1 1 1
sar -u                          # 今日のCPU
sar -r                          # 今日のメモリ
sar -u 1 3                      # 今から1秒ごとに3回
```

「昨夜3時ごろ重かった」という調査では、`sar -u -f /var/log/sa/sa<日>` で過去の日を見ます。記録は起動していた間の分だけです。

## 5. ログを絞り込む

```bash
logger -t myapp -p user.err 'payment failed id=123'
logger -t myapp -p user.info 'payment ok id=124'
sudo journalctl -t myapp --no-pager
sudo journalctl -t myapp -p err --no-pager              # エラー以上
sudo journalctl -t myapp -g 'id=12[0-3]' --no-pager     # 正規表現
sudo journalctl --since '10 min ago' -p warning --no-pager | tail -n 5
sudo journalctl -t myapp -n 1 -o json-pretty --no-pager
```

| 指定 | 意味 |
|---|---|
| `-u nginx` | サービス |
| `-p err` | 重要度 |
| `--since` / `--until` | 時間の範囲 |
| `-f` | 流れてくるログを追い続ける |
| `-b` | 今回の起動以降 |

## 6. アクセスログを集計する

```bash
sudo systemctl start nginx
for i in 1 2 3 4 5; do curl -s -o /dev/null http://localhost/; done
for i in 1 2 3; do curl -s -o /dev/null http://localhost/missing; done
sudo awk '{print $9}' /var/log/nginx/access.log | sort | uniq -c | sort -rn
sudo awk '$9 == 404 {print $7}' /var/log/nginx/access.log | sort | uniq -c
```

9列目がステータスコード、7列目がパスです。CloudWatchのメトリクスフィルターで404を数えるのと同じことをしています。

## 7. ログのローテーション

放置したログは、ディスクを使い切ります。小さな例で動きを見ます。

```bash
mkdir -p ~/lr
cat > ~/lr/app.conf <<EOF
$HOME/lr/app.log {
    size 100
    rotate 3
    compress
    missingok
    copytruncate
}
EOF
seq 100 > ~/lr/app.log
/usr/sbin/logrotate -d -s ~/lr/state ~/lr/app.conf       # 確認だけ
for i in 1 2 3 4 5; do
  seq 100 > ~/lr/app.log
  /usr/sbin/logrotate -s ~/lr/state ~/lr/app.conf
done
ls -l ~/lr
```

5回実行しても、残るのは `rotate 3` の3世代です。

```bash
cat /etc/logrotate.d/nginx
systemctl list-timers logrotate.timer --no-pager
```

nginxの設定では、`postrotate` でプロセスに合図を送り、新しいファイルを開き直させています。合図がないと、名前を変えた古いファイルに書き続けます。`copytruncate` は、合図を受け取れないアプリ向けの方法で、切り替えの瞬間のログを失うことがあります。

## 壊して直す

原因を知らないつもりで調べてみます。

```bash
sudo systemd-run --unit=mystery -p CPUQuota=80% bash -c 'while :; do :; done'
sleep 2
ps -eo pid,%cpu,cmd --sort=-%cpu | head -n 3                              # 1. 原因のプロセス
pid=$(systemctl show mystery -p MainPID --value)
systemctl status "$pid" --no-pager | head -n 5                            # 2. どのサービスか
sudo systemctl stop mystery                                               # 3. サービスごと止める
```

`systemctl status` にPIDを渡すと、そのプロセスが属するサービスがわかります。`kill` しても `Restart=` の設定で復活することがあるので、サービスとして止めます。

## 確認問題

1. 4コアのサーバーで、load averageが4でした。危険な状態ですか。
2. `free` の列がほとんど0ですが、`available` は十分あります。対処が必要ですか。
3. CPU使用率は低いのに遅いとき、次に何を見ますか。

<details>
<summary>答え</summary>

1. それだけでは危険とは言えない。ちょうど使い切っている程度。1分、5分、15分の値が増えているか、応答時間が悪化しているかも見る。
2. 不要。Linuxは空きメモリをキャッシュに使い、必要になれば明け渡す。
3. `vmstat` の `wa` と `b`、`iostat -x`、スワップ (`si` / `so`)。問題がなければ、DBや外部APIなど、ほかの処理を待っていないかを調べる。

</details>

## 片付け

```bash
rm -r ~/lr
sudo systemctl stop nginx
```
