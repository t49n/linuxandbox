# linuxandbox

AWSのサービスに対応するLinuxの技術を、podmanのコンテナ1つで学ぶための環境です。

## 学習項目一覧

- EC2 → `ssh`, `bash`, `systemd`, `sshd`
- EBS → `lsblk`, `fdisk`, `mkfs.ext4`, `mount`, `fstab`
- S3 → `rsync`, `scp`, `rclone`, `minio`
- VPC → `ip`, `ss`, `netplan`, `nmcli`
- Security Group → `ufw`, `firewalld`, `iptables`, `nftables`
- IAM → `useradd`, `groupadd`, `sudo`, `chmod`, `chown`, `setfacl`
- CloudWatch → `journalctl`, `top`, `htop`, `sar`, `vmstat`, `iostat`, `logrotate`
- ALB / ELB → `nginx`, `haproxy`, `apache httpd`
- Route 53 → `dig`, `nslookup`, `resolvectl`, `named`
- RDS → `mysql`, `mariadb`, `postgresql`, `redis`
- Lambda → `cron`, `systemd timer`, `bash`, `python`
- ECS / EKS → `docker`, `podman`, `containerd`, `kubectl`, `kubelet`
- CloudFormation / Terraform → `terraform`, `ansible`, `bash`

## 使い方

必要なもの: `podman`、`make`

```sh
make build   # イメージをビルドする
make bash    # コンテナに入る (未作成・停止中なら自動で起動する)
make help    # コマンド一覧
```

初回の `make bash` は、コンテナの作成に30秒ほどかかることがあります。

| 項目 | 内容 |
|---|---|
| コンテナ名 | `lab` |
| ユーザー | `learner` / パスワード `learner` (`sudo` はパスワード不要) |
| 作業ディレクトリ | `/work` (このリポジトリをマウント) |
| SSH | ホストの `127.0.0.1:2222` → コンテナの22番 |
| HTTP | ホストの `127.0.0.1:8080` → コンテナの80番 |

ポートが使用中なら、初回起動時に `make bash SSH_PORT=2223 HTTP_PORT=8081` のように変更できます。

`exit` で抜けてもコンテナは動き続けます。止める・作り直すときはホストで次を実行します。

```sh
podman stop lab    # 停止 (変更は残る)
podman rm -f lab   # 削除 (/work 以外の変更はすべて消える)
```

設定を壊しても、`podman rm -f lab` のあと `make bash` で初期状態に戻せます。
`make build` し直した場合も、コンテナを作り直すまで反映されません。

> パスワードが単純な学習専用の環境です。ポートを外部に公開しないでください。

## 学習メニュー

「ホストで」と書いていないコマンドは、`make bash` で入ったコンテナの中で実行します。

### サービス管理の基本 (EC2: systemd)

すべてのミドルウェアに共通する操作です。`nginx` を各サービス名に置き換えて使います。

```bash
sudo systemctl start nginx              # 起動
systemctl status nginx --no-pager       # 状態
sudo systemctl enable nginx             # コンテナ起動時に自動起動
sudo journalctl -u nginx -n 20 --no-pager  # ログ
sudo ss -tlnp                           # 待ち受けポート
sudo systemctl stop nginx               # 停止
```

サービス名: `sshd` `nginx` `httpd` `haproxy` `mariadb` `postgresql` `valkey` `named` `crond` `firewalld`

### SSH (EC2)

ホストで、まずパスワード (`learner`) でログインします。

```sh
ssh -p 2222 learner@localhost
```

次に、ホストで学習用の鍵を作り、公開鍵認証を試します。

```sh
ssh-keygen -t ed25519 -f ~/.ssh/linuxandbox -N ''
ssh-copy-id -i ~/.ssh/linuxandbox.pub -p 2222 learner@localhost
ssh -i ~/.ssh/linuxandbox -p 2222 learner@localhost
```

コンテナを作り直すとホスト鍵が変わり、警告が出ることがあります。その場合はホストで `ssh-keygen -R '[localhost]:2222'` を実行します。

試してみよう: `/etc/ssh/sshd_config` で `PasswordAuthentication no` にし、`sudo sshd -t` で文法を確認してから `sudo systemctl reload sshd` で反映する。

### nginx / Apache httpd (ALB)

nginxは80番、httpdは8080番で待ち受けるので、同時に起動できます。

```bash
echo 'hello from nginx' | sudo tee /usr/share/nginx/html/hello.txt
echo 'hello from httpd' | sudo tee /var/www/html/hello.txt
sudo systemctl start nginx httpd
curl http://localhost/hello.txt
curl http://localhost:8080/hello.txt
sudo nginx -t      # 設定の文法チェック
sudo httpd -t
```

nginxはホストのブラウザからも <http://localhost:8080/hello.txt> で見られます。

nginxをリバースプロキシにして、httpdへ転送します。

```bash
sudo tee /etc/nginx/default.d/proxy.conf <<'EOF'
location /app/ {
    proxy_pass http://127.0.0.1:8080/;
}
EOF
sudo nginx -t && sudo systemctl reload nginx
curl http://localhost/app/hello.txt     # httpdの応答が返る
```

### HAProxy (ALB / ELB)

上のnginxとhttpdを起動したまま、8000番で受けて2台に振り分けます。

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
EOF
sudo haproxy -c -f /etc/haproxy/haproxy.cfg -f /etc/haproxy/conf.d
sudo systemctl restart haproxy
for i in 1 2 3 4; do curl -s http://localhost:8000/hello.txt; done
```

nginxとhttpdの応答が交互に返ります。

試してみよう: `sudo systemctl stop httpd` してから再度アクセスし、ヘルスチェックで切り離される様子を見る。

### PostgreSQL (RDS)

初回だけデータベースの初期化が必要です。

```bash
sudo postgresql-setup --initdb
sudo systemctl start postgresql
sudo -iu postgres psql -c 'SELECT version();'
```

ユーザーとデータベースを作ります。

```bash
sudo -iu postgres psql <<'EOF'
CREATE ROLE app LOGIN PASSWORD 'app';
CREATE DATABASE appdb OWNER app;
EOF
```

初期設定のTCP接続はOSユーザー名で認証する `ident` 方式なので、パスワード認証に変えて接続します。

```bash
sudo sed -i -E 's/^(host\s+all\s+all\s+.*)ident$/\1scram-sha-256/' /var/lib/pgsql/data/pg_hba.conf
sudo systemctl reload postgresql
export PGPASSWORD=app
psql -h localhost -U app appdb <<'EOF'
CREATE TABLE users (id serial PRIMARY KEY, name text);
INSERT INTO users (name) VALUES ('alice'), ('bob');
SELECT * FROM users;
EOF
```

バックアップとリストア (RDSのスナップショットに相当) を試します。

```bash
export PGPASSWORD=app
pg_dump -h localhost -U app appdb > ~/appdb.sql
psql -h localhost -U app appdb -c 'DROP TABLE users;'
psql -h localhost -U app appdb < ~/appdb.sql
psql -h localhost -U app appdb -c 'SELECT * FROM users;'
```

対話モードは `psql -h localhost -U app appdb` です。`\l` でDB一覧、`\dt` でテーブル一覧、`\q` で終了します。

### MariaDB (RDS)

```bash
sudo systemctl start mariadb
sudo mariadb <<'EOF'
CREATE DATABASE appdb;
CREATE USER 'app'@'localhost' IDENTIFIED BY 'app';
GRANT ALL PRIVILEGES ON appdb.* TO 'app'@'localhost';
EOF
mariadb -u app -papp appdb <<'EOF'
CREATE TABLE users (id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50));
INSERT INTO users (name) VALUES ('alice'), ('bob');
SELECT * FROM users;
EOF
mariadb-dump -u app -papp appdb > ~/appdb-mariadb.sql
```

対話モードは `mariadb -u app -papp appdb` です。

### Redis (ElastiCache)

実体はRedis互換のValkeyで、サービス名も `valkey` です。

```bash
sudo systemctl start valkey
redis-cli SET greeting hello
redis-cli GET greeting
redis-cli SET session abc EX 60    # 60秒で消えるキー
redis-cli TTL session
redis-cli INFO memory | head -5
```

### DNS (Route 53)

```bash
dig example.com +short
nslookup example.com
resolvectl status --no-pager
```

BIND (`named`) で自分のゾーン `lab.test` を作ります。

```bash
sudo tee /var/named/lab.test.zone <<'EOF'
$TTL 300
@    IN SOA ns.lab.test. admin.lab.test. (1 3600 600 86400 300)
     IN NS  ns.lab.test.
ns   IN A   127.0.0.1
www  IN A   192.0.2.10
EOF
sudo tee -a /etc/named.conf <<'EOF'
zone "lab.test" IN { type primary; file "lab.test.zone"; };
EOF
sudo named-checkconf
sudo named-checkzone lab.test /var/named/lab.test.zone
sudo systemctl restart named
dig @127.0.0.1 www.lab.test +short      # 192.0.2.10
```

### ファイアウォール (Security Group)

firewalldは最初から動いていて、HTTPは許可されていません。

```bash
sudo systemctl start nginx
sudo firewall-cmd --list-all
```

遮断の確認は、ホストで別のコンテナから接続して行います。

```sh
podman run --rm --network lab-net linuxandbox curl -sS -m 5 http://lab/
```

接続できないことを確認したら、コンテナの中でHTTPを許可し、もう一度上のコマンドを実行します。今度は応答が返ります。

```bash
sudo firewall-cmd --add-service=http    # 一時的 (永続化は --permanent を付けて --reload)
sudo nft list ruleset | head -20        # 実際に作られたルール
```

元に戻すには `sudo firewall-cmd --remove-service=http` を実行します。

> ホストから `localhost:8080` への接続は、podmanの仕組み上、許可前でも通ることがあります。

### ネットワーク (VPC)

```bash
ip addr
ip route
ss -tln
nmcli device
sudo timeout 5 tcpdump -i any -c 5 -nn || true
```

### ユーザーと権限 (IAM)

```bash
sudo useradd alice
sudo groupadd dev
sudo usermod -aG dev alice
id alice
sudo install -d -m 2770 -g dev /srv/dev         # devグループ専用
ls /srv/dev || echo 'learnerは入れない'
sudo setfacl -m u:learner:rx /srv/dev           # learnerだけ個別に許可
ls /srv/dev && getfacl /srv/dev
```

### ストレージ (EBS)

ファイルをディスクに見立てて、パーティションとファイルシステムを作ります。

```bash
truncate -s 100M ~/disk.img
echo ',,L' | /usr/sbin/sfdisk ~/disk.img
/usr/sbin/fdisk -l ~/disk.img
truncate -s 50M ~/fs.img
/usr/sbin/mkfs.ext4 -q ~/fs.img
/usr/sbin/dumpe2fs -h ~/fs.img | head -5
```

このコンテナではループデバイスを使えないので、作ったイメージはマウントできません。
`mount` と `fstab` の書き方は `tmpfs` で練習できます。

```bash
sudo mkdir -p /mnt/data
echo 'tmpfs /mnt/data tmpfs size=10M 0 0' | sudo tee -a /etc/fstab
sudo mount /mnt/data
df -h /mnt/data
```

### ファイル転送とオブジェクトストレージ (S3)

```bash
mkdir -p ~/src && echo data > ~/src/a.txt
rsync -av ~/src/ ~/backup/
```

`rclone` は、S3互換のサーバーにもなります。minioの代わりに使えます。

```bash
sudo mkdir -p /srv/s3
sudo systemd-run --unit=lab-s3 rclone serve s3 /srv/s3 --addr 127.0.0.1:9000 --auth-key labkey,labsecret
rclone config create lab s3 provider=Rclone endpoint=http://127.0.0.1:9000 access_key_id=labkey secret_access_key=labsecret
sleep 2
rclone mkdir lab:mybucket
rclone sync ~/src lab:mybucket
rclone ls lab:mybucket
```

終了は `sudo systemctl stop lab-s3` です。

### 定期実行 (Lambda)

systemd timerで、1分ごとにスクリプトを動かします。

```bash
sudo tee /etc/systemd/system/hello.service <<'EOF'
[Service]
Type=oneshot
ExecStart=/usr/bin/echo hello from timer
EOF
sudo tee /etc/systemd/system/hello.timer <<'EOF'
[Timer]
OnCalendar=*-*-* *:*:00
[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now hello.timer
systemctl list-timers --no-pager
sudo systemctl start hello.service      # 待たずに手動実行
sudo journalctl -u hello.service -n 5 --no-pager
```

cronで同じことをする場合は次のとおりです。

```bash
echo '* * * * * date >> $HOME/cron.log' | crontab -
crontab -l
```

1分ほど待って `cat ~/cron.log` で確認します。止めるには `crontab -r` と `sudo systemctl disable --now hello.timer` を実行します。

### 監視とログ (CloudWatch)

```bash
top -b -n 1 | head -15      # 対話画面は top または htop
vmstat 1 3
iostat 1 2
sar -u 1 3
sudo journalctl -p warning -n 20 --no-pager
sudo logrotate -d /etc/logrotate.conf 2>&1 | head -20   # 実行せずに確認
```

CPUやメモリの値には、コンテナだけでなくホスト全体のものが含まれます。

### 構成管理 (CloudFormation / Terraform)

Ansibleで、nginxのページ配置と起動を自動化します。

```bash
cat > ~/site.yml <<'EOF'
- hosts: localhost
  connection: local
  become: true
  tasks:
    - name: ページを置く
      ansible.builtin.copy:
        content: "deployed by ansible\n"
        dest: /usr/share/nginx/html/ansible.txt
    - name: nginxを起動する
      ansible.builtin.systemd_service:
        name: nginx
        state: started
EOF
ansible-playbook ~/site.yml
curl http://localhost/ansible.txt
```

もう一度実行すると `changed=0` になり、冪等性を確認できます。

## この環境で扱わないもの

| 項目 | 代わりの方法 |
|---|---|
| ループデバイスの `mount` | WSL2側またはVMで試す |
| コンテナ (ECS / EKS) | `podman` はホスト側で試す。Kubernetesはホストで kind や minikube を使う |
| `terraform`、`docker`、`ufw`、`netplan` | 未導入 |

## 困ったとき

- サービスが起動しない: `systemctl status <サービス名>` と `sudo journalctl -u <サービス名>` を見る
- 失敗しているサービスを探す: `systemctl --failed`
- 元に戻したい: ホストで `podman rm -f lab` のあと `make bash`
