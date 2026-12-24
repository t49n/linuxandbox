# 07. Redis (ElastiCache)

データをメモリに置く、高速なキーバリューストアです。実体はRedis互換のValkeyで、サービス名も `valkey` です。

## 学ぶこと

- 期限付きのキーと、用途に合わせたデータ型
- メモリがいっぱいになったときの動作
- データの永続化

## AWSとの対応

| ElastiCache | Valkey |
|---|---|
| パラメータグループ | `/etc/valkey/valkey.conf`、`CONFIG SET` |
| 認証トークン | `requirepass` |
| バックアップ | `BGSAVE` で作る `dump.rdb` |
| Evictionsメトリクス | `INFO stats` の `evicted_keys` |

## 1. 値と期限

```bash
sudo systemctl start valkey
redis-cli SET greeting hello
redis-cli GET greeting
redis-cli SET session:abc alice EX 60    # 60秒で消える
redis-cli TTL session:abc
redis-cli TTL greeting                   # -1: 期限なし
redis-cli TTL nothing                    # -2: キーがない
```

キャッシュには必ず期限を付けます。元のデータが変わっても古い値が残り続けるのを防ぐためです。

## 2. データ型を使い分ける

```bash
# 数値: アクセスカウンター
redis-cli INCR hits
redis-cli INCR hits
# リスト: 簡単なキュー (左から入れて右から出す)
redis-cli LPUSH queue job1 job2
redis-cli RPOP queue
# ハッシュ: 1件のレコード
redis-cli HSET user:1 name alice age 20
redis-cli HGETALL user:1
# ソート済みセット: ランキング
redis-cli ZADD rank 10 alice 30 bob
redis-cli ZREVRANGE rank 0 -1 WITHSCORES
```

`INCR` は読み取りと書き込みを1つの操作で行うので、同時に実行されても数え漏れがありません。

キーの一覧は `redis-cli --scan` で見ます。`KEYS *` は全キーを調べ終わるまでほかの処理を止めるので、本番では使いません。

## 3. 排他ロック

`NX` は「キーがないときだけ書く」という指定です。

```bash
redis-cli SET lock:report worker1 NX EX 10    # OK
redis-cli SET lock:report worker2 NX EX 10    # 空: 取れなかった
```

期限を付けるのは、ロックを取ったプログラムが落ちても自動で解放されるようにするためです。

## 4. キャッシュの効果を見る

データベースの代わりに、1秒かかる処理を用意します。

```bash
get_price() {
  local v
  v=$(redis-cli GET price:1)
  if [ -n "$v" ]; then echo "cache: $v"; return; fi
  sleep 1                                  # 遅い問い合わせのつもり
  redis-cli SET price:1 500 EX 30 >/dev/null
  echo "db: 500"
}
time get_price
time get_price
```

2回目はキャッシュから返るので、ほぼ時間がかかりません。先にキャッシュを見て、なければ元データから読んで書き込む、この形をキャッシュアサイドと呼びます。

## 5. メモリの上限と追い出し

上限を3MBにして、入りきらない量を書き込みます。

```bash
redis-cli CONFIG SET maxmemory 3mb
redis-cli CONFIG SET maxmemory-policy allkeys-lru
v=$(printf 'x%.0s' {1..1000})
for i in {1..3000}; do echo "SET k$i $v"; done | redis-cli --pipe
redis-cli DBSIZE
redis-cli INFO stats | grep evicted_keys
```

3000件書いても、残るのは2000件弱です。使われていないキーから捨てられました。

| 方針 | 動作 | 用途 |
|---|---|---|
| `noeviction` | 書き込みをエラーにする | 消えては困るデータ |
| `allkeys-lru` | 最近使われていないキーを捨てる | 一般的なキャッシュ |
| `volatile-ttl` | 期限付きのうち、期限が近いものを捨てる | 期限なしのキーと混在 |

ElastiCacheで `Evictions` が増え続けるなら、メモリ不足のサインです。

## 6. 永続化

```bash
redis-cli CONFIG SET maxmemory 0
redis-cli FLUSHALL
redis-cli SET keep me
redis-cli BGSAVE
sleep 1
sudo ls -l /var/lib/valkey/dump.rdb
sudo systemctl restart valkey
redis-cli GET keep
```

| 方式 | 内容 | 失う可能性のある範囲 |
|---|---|---|
| RDB (`dump.rdb`) | ある時点の全体を保存 | 最後の保存以降 |
| AOF (`appendonly yes`) | 書き込みを順に記録 | 既定で最大およそ1秒分 |

## 壊して直す

メモリ不足で書き込めない状態を作ります。

```bash
redis-cli CONFIG SET maxmemory-policy noeviction
redis-cli CONFIG SET maxmemory 1
redis-cli SET new value || true
redis-cli GET keep                      # 読み取りはできる
```

```text
OOM command not allowed when used memory > 'maxmemory'.
```

```bash
redis-cli CONFIG SET maxmemory 0        # 0 は上限なし
redis-cli SET new value
```

`CONFIG SET` の変更は再起動で消えます。残すには設定ファイルに書きます。

## 確認問題

1. Redisを唯一のデータ保存先にするとき、何に注意しますか。
2. キャッシュに期限を付けないと、何が起きますか。
3. セッションをWebサーバーの中ではなくRedisに置くと、何がよくなりますか。

<details>
<summary>答え</summary>

1. 既定の設定では、障害時に最後の保存以降のデータを失う。メモリの上限と追い出しの方針でも消えることがある。
2. 元データを更新しても古い値が返り続ける。メモリも減らない。
3. どのサーバーに振り分けられてもログイン状態を保てる。サーバーの増減や入れ替えもしやすい。

</details>

## 片付け

```bash
redis-cli FLUSHALL
sudo systemctl stop valkey
```
