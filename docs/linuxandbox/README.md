# linuxandbox 学習メニュー

[linuxandbox/README.md](../../linuxandbox/README.md) の「学習メニュー」を、1テーマ1ファイルで詳しくしたものです。
環境の作り方と起動方法は、元のREADMEを参照してください。

## 進め方

上から順に進めるのがおすすめです。前提があるのは次の3つだけで、ほかは単独で始められます。

- 04 は 03 のページを使います (04 の「準備」だけでも作れます)
- 09 と 16 は nginx を使うので、03 を先に読むと理解しやすくなります

| # | テーマ | 対応するAWS | 主なコマンド |
|---|---|---|---|
| 01 | [サービス管理](01-systemd.md) | EC2 | `systemctl`, `journalctl` |
| 02 | [SSH](02-ssh.md) | EC2 (キーペア) | `ssh`, `ssh-keygen`, `sshd` |
| 03 | [nginx / Apache httpd](03-web.md) | ALB, ACM | `nginx`, `httpd`, `curl`, `openssl` |
| 04 | [HAProxy](04-haproxy.md) | ALB / ELB | `haproxy` |
| 05 | [PostgreSQL](05-postgresql.md) | RDS | `psql`, `pg_dump`, `pg_restore` |
| 06 | [MariaDB](06-mariadb.md) | RDS | `mariadb`, `mariadb-dump` |
| 07 | [Redis (Valkey)](07-redis.md) | ElastiCache | `redis-cli` |
| 08 | [DNS](08-dns.md) | Route 53 | `dig`, `named` |
| 09 | [ファイアウォール](09-firewall.md) | Security Group, NACL | `firewall-cmd`, `nft` |
| 10 | [ネットワーク](10-network.md) | VPC | `ip`, `ss`, `tcpdump` |
| 11 | [ユーザーと権限](11-users.md) | IAM | `useradd`, `sudo`, `setfacl` |
| 12 | [ストレージ](12-storage.md) | EBS | `sfdisk`, `mkfs.ext4`, `mount` |
| 13 | [ファイル転送とオブジェクトストレージ](13-object-storage.md) | S3 | `rsync`, `rclone` |
| 14 | [定期実行](14-scheduling.md) | Lambda, EventBridge | `systemd timer`, `cron` |
| 15 | [監視とログ](15-monitoring.md) | CloudWatch | `top`, `sar`, `journalctl`, `logrotate` |
| 16 | [構成管理](16-ansible.md) | CloudFormation | `ansible-playbook` |

ECS / EKS と `terraform` は、このコンテナでは扱いません。代わりの方法は元のREADMEの「この環境で扱わないもの」にあります。

## 読み方

- `bash` のコードブロックはコンテナの中 (`make bash` のあと)、`sh` のコードブロックはホストで実行します。
- `text` のコードブロックは出力例です。日時、PID、IDなどは環境によって変わります。
- 「壊して直す」は、わざと失敗させて原因を調べる練習です。エラーが出るのが正しい動作です。
- 「確認問題」は、答えを開く前に自分の言葉で説明してみてください。
- 各ファイルの「片付け」で、ほかのテーマに影響する設定を戻します。うまく戻せないときは、ホストで `podman rm -f lab` のあと `make bash` を実行します (`/work` 以外はすべて消えます)。

## この環境で知っておくこと

- 時刻はUTCです。日本時間より9時間遅れて表示されます。
- `ping` は `sudo` を付けないと `Operation not permitted` になります。
- `localhost` はIPv6の `::1` に解決されることがあります。IPv4だけで待ち受ける設定を試すときは `127.0.0.1` と書きます。
- `sudo ss -tlnp` でも、別ユーザーで動くサービスのプロセス名は表示されないことがあります。
