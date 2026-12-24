# 05. PostgreSQL (RDS)

RDSが裏側で行っている初期化・認証・バックアップを、自分の手で行います。

## 学ぶこと

- 接続の認証方式と `pg_hba.conf`
- トランザクションとインデックスの効果
- 論理バックアップとリストア
- 遅いSQLの見つけ方

## AWSとの対応

| RDS | PostgreSQL |
|---|---|
| DBインスタンスの作成 | `postgresql-setup --initdb` |
| マスターユーザー | `postgres` ロール |
| パラメータグループ | `postgresql.conf`、`ALTER SYSTEM` |
| スナップショット | `pg_dump` (仕組みは異なる。手順5を参照) |
| Performance Insights | `pg_stat_activity`、スロークエリログ |

## 1. 初期化して起動する

初期化は初回だけです。

```bash
sudo postgresql-setup --initdb
sudo systemctl start postgresql
sudo -iu postgres psql -c 'SELECT version();'
```

`sudo -iu postgres` でOSユーザーを切り替えると、パスワードなしで入れます。同じ名前のOSユーザーなら許可する `peer` 認証のためです。

## 2. アプリ用のユーザーとDBを作る

```bash
sudo -iu postgres psql <<'EOF'
CREATE ROLE app LOGIN PASSWORD 'app';
CREATE DATABASE appdb OWNER app;
EOF
```

アプリに管理者 `postgres` を使わせません。SQLインジェクションなどの被害を、`appdb` の中だけに抑えるためです。

## 3. パスワードで接続できるようにする

そのままでは失敗します。

```bash
export PGPASSWORD=app
psql -h localhost -U app appdb -c 'SELECT 1;' || true
```

```text
FATAL:  Ident authentication failed for user "app"
```

どの接続をどの方式で認証するかは `pg_hba.conf` に書かれています。上から順に見て、最初に一致した行だけが使われます。

```bash
sudo grep -vE '^#|^$' /var/lib/pgsql/data/pg_hba.conf
sudo sed -i -E 's/^(host\s+all\s+all\s+.*)ident$/\1scram-sha-256/' /var/lib/pgsql/data/pg_hba.conf
sudo systemctl reload postgresql
sleep 1
psql -h localhost -U app appdb -c 'SELECT current_user;'
```

## 4. テーブルとトランザクション

```bash
psql -h localhost -U app appdb <<'EOF'
CREATE TABLE users (id serial PRIMARY KEY, name text);
INSERT INTO users (name) VALUES ('alice'), ('bob');
BEGIN;
DELETE FROM users;
SELECT count(*) FROM users;
ROLLBACK;
SELECT * FROM users;
EOF
```

`BEGIN` の中で全件消しても、`ROLLBACK` で元に戻ります。本番で手作業の更新をするときは、`BEGIN` してから件数を確認し、`COMMIT` します。

よく使う対話モード (`psql -h localhost -U app appdb`) のコマンド:

| 入力 | 意味 |
|---|---|
| `\l` | DB一覧 |
| `\dt` | テーブル一覧 |
| `\d users` | テーブルの定義 |
| `\x` | 縦表示の切り替え |
| `\q` | 終了 |

## 5. バックアップとリストア

```bash
pg_dump -Fc -h localhost -U app appdb > ~/appdb.dump
pg_restore -l ~/appdb.dump | grep -v '^;'        # 中身の一覧
psql -h localhost -U app appdb -c 'DROP TABLE users;'
pg_restore -h localhost -U app -d appdb --clean --if-exists ~/appdb.dump
psql -h localhost -U app appdb -c 'SELECT * FROM users;'
```

`-Fc` は圧縮された形式で、リストア時に対象を選べます。SQLのまま読みたいときは `-Fc` を外します。

`pg_dump` で戻せるのは**取得した時点**だけです。RDSのスナップショットはストレージ全体の複製で、自動バックアップは変更ログ (WAL) も使って任意の時点に戻せます。

> `pg_restore -t users` で1テーブルだけ戻すと、主キーと `id` の自動採番は復元されません。戻した後に `\d users` で定義を確認してください。

## 6. インデックスの効果を見る

```bash
psql -h localhost -U app appdb <<'EOF'
CREATE TABLE logs AS
  SELECT g AS id, md5(g::text) AS token FROM generate_series(1, 200000) g;
ANALYZE logs;
EXPLAIN ANALYZE SELECT * FROM logs WHERE token = md5('500');
CREATE INDEX ON logs (token);
EXPLAIN ANALYZE SELECT * FROM logs WHERE token = md5('500');
EOF
```

| | 作成前 | 作成後 |
|---|---|---|
| 方法 | `Seq Scan` (全行を読む) | `Index Scan` |
| 実行時間の例 | 6.3ms | 0.04ms |

インデックスには、書き込みが遅くなり容量も増えるという代償があります。全列に付けるものではありません。

## 7. 遅いSQLを記録する

```bash
sudo -iu postgres psql -c "ALTER SYSTEM SET log_min_duration_statement = '100ms';" -c 'SELECT pg_reload_conf();'
psql -h localhost -U app appdb -c 'SELECT pg_sleep(0.3);'
sudo sh -c 'grep duration /var/lib/pgsql/data/log/*.log'
```

今動いているSQLは `pg_stat_activity` で見ます。

```bash
sudo -iu postgres psql -c "SELECT pid, usename, state, left(query, 40) AS query FROM pg_stat_activity WHERE backend_type = 'client backend';"
```

## 壊して直す

存在しないDB、間違ったパスワード、止まったサーバーで、エラーの違いを見比べます。

```bash
psql -h localhost -U app nodb -c 'SELECT 1;' || true
PGPASSWORD=wrong psql -h localhost -U app appdb -c 'SELECT 1;' || true
sudo systemctl stop postgresql
psql -h localhost -U app appdb -c 'SELECT 1;' || true
sudo systemctl start postgresql
psql -h localhost -U app appdb -c 'SELECT 1;'
```

| メッセージ | 原因 |
|---|---|
| `database "nodb" does not exist` | 認証は通っている。DB名の間違い |
| `password authentication failed` | ユーザー名かパスワードの間違い |
| `Connection refused` | サーバーの停止、ポートの間違い |
| 時間切れ | 経路上の遮断。RDSならSecurity Groupを疑う |

## 確認問題

1. `pg_hba.conf` の下のほうに許可の行を足したのに効きません。なぜですか。
2. `pg_dump` の後に登録されたデータは、リストアで戻りますか。
3. インデックスがあるのに `Seq Scan` になりました。必ず異常ですか。

<details>
<summary>答え</summary>

1. 上の行が先に一致している可能性がある。最初に一致した行で決まる。`reload` 忘れの可能性もある。
2. 戻らない。取得時点のデータだけになる。
3. 異常とは限らない。行数が少ない、または大部分の行が条件に合うときは、全行を読むほうが速いとPostgreSQLが判断する。

</details>

## 片付け

```bash
sudo -iu postgres psql -c 'DROP DATABASE appdb;' -c 'DROP ROLE app;' -c 'ALTER SYSTEM RESET log_min_duration_statement;'
sudo systemctl stop postgresql
rm ~/appdb.dump
unset PGPASSWORD
```
