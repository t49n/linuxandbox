# 10. ネットワーク (VPC)

ネットワークの状態を調べるコマンドを使い、後半ではコンテナの中に小さなVPCを作ります。

## 学ぶこと

- IPアドレス、経路、待ち受けポートの調べ方
- サブネットとルートテーブルの仕組み
- パケットの観察

## AWSとの対応

| VPC | Linux |
|---|---|
| ENI | ネットワークインターフェース (`ip addr`) |
| サブネット | 同じネットワークのアドレス範囲 |
| ルートテーブル | `ip route` |
| VPCのルーター | `ip_forward` を有効にしたLinux |
| VPCフローログ | `tcpdump` (より詳しく、中身まで見える) |

## 1. 自分の状態を調べる

```bash
ip -br addr
ip route
ip route get 1.1.1.1      # この宛先にはどの経路を使うか
ip neigh                  # 同じネットワークの相手のMACアドレス
nmcli device
```

```text
default via 10.89.0.1 dev eth0 ...
10.89.0.0/24 dev eth0 ... src 10.89.0.2
```

- 2行目: `10.89.0.0/24` 宛ては `eth0` から直接届く (VPCの `local` ルートに近い)
- 1行目: それ以外は `10.89.0.1` に渡す (`0.0.0.0/0` のルートに相当)

複数の経路に一致するときは、範囲が最も狭いものが選ばれます。ルートテーブルも同じです。

## 2. CIDRを計算する

```bash
python3 - <<'EOF'
import ipaddress
vpc = ipaddress.ip_network('10.0.0.0/16')
print(vpc.num_addresses)
print([str(n) for n in list(vpc.subnets(new_prefix=24))[:3]])
print(ipaddress.ip_address('10.0.1.50') in ipaddress.ip_network('10.0.1.0/24'))
EOF
```

`/24` は256個のアドレスです。AWSではサブネットごとに5個が予約されるので、使えるのは251個です。

## 3. 待ち受けと接続を調べる

```bash
sudo systemctl start nginx
ss -tln      # 待ち受け中のTCPポート
ss -tan      # すべてのTCP接続
```

| `Local Address` | 意味 |
|---|---|
| `0.0.0.0:80` | すべてのIPv4アドレスで受ける |
| `[::]:80` | すべてのIPv6アドレスで受ける |
| `127.0.0.1:5432` | 自分自身からの接続だけを受ける |

外からつながらない原因が `127.0.0.1` での待ち受けだった、ということはよくあります。

## 4. 届くかどうかを段階的に調べる

```bash
sudo ping -c 2 1.1.1.1                                             # 相手まで届くか
dig +short example.com                                             # 名前を引けるか
curl -sS -o /dev/null -w '%{http_code}\n' https://example.com/     # アプリが応答するか
```

どの段階で失敗するかで、原因の範囲を絞れます。Security GroupがICMPを許可していないと `ping` だけ失敗するので、`ping` の失敗だけで「届かない」とは決められません。

## 5. パケットを見る

```bash
sudo timeout 5 tcpdump -i any -nn -c 8 port 80 &
sleep 1
curl -s -o /dev/null http://127.0.0.1/
wait
```

最初の3行がTCPの接続開始 (3ウェイハンドシェイク) です。

| `Flags` | 意味 |
|---|---|
| `[S]` | 接続したい (SYN) |
| `[S.]` | 了解 (SYN-ACK) |
| `[.]` | 確認 (ACK) |
| `[P.]` | データ |
| `[F.]` / `[R]` | 終了 / 強制切断 |

`[S]` だけが繰り返されて `[S.]` がなければ、途中か相手側で無視されています。

## 6. 小さなVPCを作る

ネットワーク名前空間は、独立したネットワークを持つ「仮想のサーバー」です。3つ作ってつなぎます。

```text
web (10.0.1.10) --- 10.0.1.0/24 --- router --- 10.0.2.0/24 --- db (10.0.2.10)
```

```bash
for ns in web router db; do sudo ip netns add $ns; done
sudo ip link add web0 netns web type veth peer name r-web netns router
sudo ip link add db0  netns db  type veth peer name r-db  netns router
sudo ip -n web    addr add 10.0.1.10/24 dev web0
sudo ip -n db     addr add 10.0.2.10/24 dev db0
sudo ip -n router addr add 10.0.1.1/24 dev r-web
sudo ip -n router addr add 10.0.2.1/24 dev r-db
sudo ip -n web link set web0 up
sudo ip -n db link set db0 up
sudo ip -n router link set r-web up
sudo ip -n router link set r-db up
sleep 1
sudo ip netns exec web ping -c 1 10.0.1.1               # ルーターまでは届く
sudo ip netns exec web ping -c 1 -W 2 10.0.2.10 || true # dbには届かない
```

最後は `Network is unreachable` です。`web` に `10.0.2.0/24` への経路がありません。両側に追加します。

```bash
sudo ip -n web route add default via 10.0.1.1
sudo ip -n db  route add default via 10.0.2.1
sudo ip netns exec web ping -c 1 -W 2 10.0.2.10 || true # まだ届かない
```

エラーが出なくなった代わりに、応答がありません。`router` が転送を許可していないためです。

```bash
sudo ip netns exec router sh -c 'mount -t proc proc /proc && sysctl -w net.ipv4.ip_forward=1'
sudo ip netns exec web ping -c 1 10.0.2.10              # 届いた
```

`mount -t proc` は、このコンテナで `/proc/sys` が読み取り専用になっているための回避策です。普通のサーバーでは `sysctl` だけで済みます。

NATインスタンスを自作するときにも、この `ip_forward` と、EC2の「送信元/送信先チェック」の無効化が必要です。

## 壊して直す

`db` の戻りの経路だけを消します。

```bash
sudo ip -n db route del default
sudo ip netns exec web ping -c 1 -W 2 10.0.2.10 || true
sudo ip netns exec db timeout 4 tcpdump -i db0 -nn icmp &
sleep 1
sudo ip netns exec web ping -c 2 -W 1 10.0.2.10 || true
wait
```

`db` には `echo request` が届いているのに、`echo reply` が出ていません。行きだけでなく**戻りの経路**も必要だとわかります。

```bash
sudo ip -n db route add default via 10.0.2.1
sudo ip netns exec web ping -c 1 10.0.2.10
```

## 確認問題

1. パブリックサブネットとプライベートサブネットの違いを、ルートテーブルで説明してください。
2. `ss -tln` で `127.0.0.1:3306` と表示されました。別のサーバーから接続できますか。
3. `ping` は `Network is unreachable` と、応答なしとで、どう違いますか。

<details>
<summary>答え</summary>

1. `0.0.0.0/0` がインターネットゲートウェイに向いていればパブリック。向いていなければプライベートで、外に出るときはNATゲートウェイなどを使う。
2. できない。自分自身からの接続だけを受けている。
3. 前者は自分に経路がなく、送信もしていない。後者は送信したが返事がない (途中の遮断、転送の無効、戻りの経路なし)。

</details>

## 片付け

```bash
for ns in web router db; do sudo ip netns del $ns; done
sudo systemctl stop nginx
```
