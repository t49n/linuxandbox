# 06. MariaDB (RDS)

MySQL互換のデータベースです。[PostgreSQL](05-postgresql.md) と見比べながら進めると、違いがよくわかります。

## 学ぶこと

- 「ユーザー名@接続元」で決まる権限
- 読み取り専用ユーザーの作り方
- 論理バックアップと、スロークエリログ

## AWSとの対応

| RDS | MariaDB |
|---|---|
| マスターユーザー | `root` |
| パラメータグループ | `/etc/my.cnf.d/*.cnf` |
| スナップショット | `mariadb-dump` (仕組みは異なる) |
| スロークエリログの出力 | `slow_query_log` |

## PostgreSQLとの違い

| | PostgreSQL | MariaDB |
|---|---|---|
| 初期化 | 手動 (`--initdb`) | 初回起動時に自動 |
| 接続元の制限 | `pg_hba.conf` | ユーザー名の一部 (`'app'@'localhost'`) |
| テーブル一覧 | `\dt` | `SHOW TABLES;` |
| 定義の確認 | `\d users` | `SHOW CREATE TABLE users;` |

## 1. 起動してユーザーを作る

```bash
sudo systemctl start mariadb
sudo mariadb <<'EOF'
CREATE DATABASE appdb;
CREATE USER 'app'@'localhost' IDENTIFIED BY 'app';
GRANT ALL PRIVILEGES ON appdb.* TO 'app'@'localhost';
CREATE USER 'ro'@'localhost' IDENTIFIED BY 'ro';
GRANT SELECT ON appdb.* TO 'ro'@'localhost';
SHOW GRANTS FOR 'ro'@'localhost';
EOF
```

`'app'@'localhost'` と `'app'@'10.0.%'` は**別のユーザー**です。別のサーバーからアプリが接続する構成では、接続元に合わせたユーザーが必要です。

> `-papp` のようにパスワードをコマンドに書くと、履歴に残ります。学習用なので使っていますが、実際は `-p` だけにして入力します。

## 2. テーブルとトランザクション

```bash
mariadb -t -u app -papp appdb <<'EOF'
CREATE TABLE users (id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50));
INSERT INTO users (name) VALUES ('alice'), ('bob');
START TRANSACTION;
DELETE FROM users;
SELECT COUNT(*) FROM users;
ROLLBACK;
SELECT * FROM users;
EOF
```

`CREATE TABLE` や `DROP TABLE` は、MariaDBでは実行した時点で確定し、`ROLLBACK` できません。PostgreSQLでは `ROLLBACK` できます。

## 3. 権限を確かめる

```bash
mariadb -t -u ro -pro appdb -e 'SELECT * FROM users;'
mariadb -u ro -pro appdb -e "INSERT INTO users (name) VALUES ('mallory');" || true
```

2つ目は `INSERT command denied` で拒否されます。集計や調査だけの利用者には、このようなユーザーを渡します。

## 4. インデックスと実行計画

```bash
mariadb -t -u app -papp appdb <<'EOF'
CREATE TABLE logs AS SELECT seq AS id, MD5(seq) AS token FROM seq_1_to_200000;
EXPLAIN SELECT * FROM logs WHERE token = MD5('500');
CREATE INDEX idx_token ON logs (token);
EXPLAIN SELECT * FROM logs WHERE token = MD5('500');
EOF
```

`type` が `ALL` (全行を読む) から `ref` に変わり、`rows` (読む行数の見積もり) が1になります。
`seq_1_to_200000` は、連番を作るMariaDB独自の機能です。

## 5. バックアップとリストア

```bash
mariadb-dump --single-transaction -u app -papp appdb > ~/appdb-mariadb.sql
mariadb -u app -papp appdb -e 'DROP TABLE users;'
mariadb -u app -papp appdb < ~/appdb-mariadb.sql
mariadb -t -u app -papp appdb -e 'SELECT * FROM users;'
```

`--single-transaction` を付けると、InnoDBのテーブルを止めずに、ある一時点の一貫した内容を取り出せます。

## 6. スロークエリログ

設定ファイルで有効にします。RDSではパラメータグループで変更する項目です。

```bash
sudo tee /etc/my.cnf.d/lab.cnf <<'EOF'
[mariadb]
slow_query_log = 1
long_query_time = 0.5
slow_query_log_file = /var/log/mariadb/slow.log
EOF
sudo systemctl restart mariadb
mariadb -u app -papp -e 'SELECT SLEEP(1);'
sudo tail -n 5 /var/log/mariadb/slow.log
```

今動いているSQLは `sudo mariadb -e 'SHOW PROCESSLIST;'` で見られます。

## 壊して直す

設定ファイルに存在しない項目を書きます。

```bash
echo 'no_such_option = 1' | sudo tee -a /etc/my.cnf.d/lab.cnf
sudo systemctl restart mariadb || true
sudo tail -n 20 /var/log/mariadb/mariadb.log | grep ERROR
```

```text
[ERROR] /usr/libexec/mariadbd: unknown variable 'no_such_option=1'
```

`journalctl` に理由が出ないときは、サービス独自のログファイルも見ます。

```bash
sudo sed -i '/no_such_option/d' /etc/my.cnf.d/lab.cnf
sudo systemctl restart mariadb
systemctl is-active mariadb
```

## 確認問題

1. `'app'@'localhost'` だけを作り、別のサーバーから接続するとどうなりますか。
2. `DROP TABLE` を間違えて実行しました。`ROLLBACK` で戻りますか。
3. アプリ用ユーザーに `ON *.*` の権限を与えないのはなぜですか。

<details>
<summary>答え</summary>

1. 拒否される。接続元に一致するユーザーがないため。
2. 戻らない。バックアップから戻す。
3. ほかのDBやユーザー情報まで操作できてしまうから。必要なDBだけに限定する。

</details>

## 片付け

```bash
sudo mariadb -e "DROP DATABASE appdb; DROP USER 'app'@'localhost', 'ro'@'localhost';"
sudo rm /etc/my.cnf.d/lab.cnf
sudo systemctl stop mariadb
rm ~/appdb-mariadb.sql
```
