# 12. ストレージ (EBS)

ディスクを使えるようにするまでの流れと、容量不足への対応を練習します。

## 学ぶこと

- パーティション、ファイルシステム、マウントの関係
- ボリューム拡張の2段階の作業
- 容量不足の調べ方

## AWSとの対応

| EBSでの作業 | Linux |
|---|---|
| ボリュームをアタッチする | `lsblk` に新しいディスクが現れる |
| 初回の準備 | `mkfs.ext4` |
| 使えるようにする | `mount`、`/etc/fstab` |
| ボリュームのサイズを増やした後 | `growpart` と `resize2fs` |

## この環境の制限

コンテナではループデバイスを使えないため、作ったイメージはマウントできません。
ファイルシステムの作成と拡張はイメージファイルで、マウントは `tmpfs` (メモリ上の領域) で練習します。
`lsblk` に表示されるのはホスト側のディスクです。**`/dev/sd*` に対して `mkfs` などを実行しないでください。**

## 1. ディスクの状態を見る

```bash
lsblk
df -hT / /work      # 容量
df -i /             # iノード (作れるファイルの数)
```

## 2. パーティションを作る

100MBのファイルをディスクに見立てます。

```bash
truncate -s 100M ~/disk.img
printf 'label: gpt\n,40M,L\n,,L\n' | /usr/sbin/sfdisk ~/disk.img
/usr/sbin/fdisk -l ~/disk.img
```

40MBと、残り全部の2つに分かれます。
EBSのデータ用ボリュームでは、パーティションを作らずディスク全体をそのまま使うことも多く、拡張の手間が1つ減ります。

## 3. ファイルシステムを作る

```bash
truncate -s 50M ~/fs.img
/usr/sbin/mkfs.ext4 -q -L data ~/fs.img
/usr/sbin/blkid ~/fs.img                 # UUIDとラベル
/usr/sbin/dumpe2fs -h ~/fs.img 2>/dev/null | grep -E 'Inode count|Block (count|size)'
```

マウントしなくても、`debugfs` で中を操作できます。

```bash
echo 'hello ext4' > ~/hello.txt
/usr/sbin/debugfs -w -R "write $HOME/hello.txt hello.txt" ~/fs.img
/usr/sbin/debugfs -R 'ls -l' ~/fs.img | cat
/usr/sbin/debugfs -R 'cat hello.txt' ~/fs.img
```

`mkfs` は中身をすべて消します。スナップショットから作ったEBSボリュームには、すでにファイルシステムがあります。`sudo file -s /dev/nvme1n1` で `data` とだけ出たとき (空のとき) に限って実行します。

## 4. 拡張する

EBSのサイズを増やしても、`df` の値はそのままです。ディスクとファイルシステムは別々に広げます。

```bash
truncate -s 80M ~/fs.img                                       # ディスクを広げる
/usr/sbin/dumpe2fs -h ~/fs.img 2>/dev/null | grep 'Block count'   # まだ元のまま
/usr/sbin/e2fsck -f -p ~/fs.img
/usr/sbin/resize2fs ~/fs.img                                   # ファイルシステムを広げる
/usr/sbin/dumpe2fs -h ~/fs.img 2>/dev/null | grep 'Block count'   # 増えた
/usr/sbin/debugfs -R 'cat hello.txt' ~/fs.img                  # 中身は残っている
```

実際のEC2では、マウントしたまま次のように行います。

| 順番 | ext4 | xfs (Amazon Linuxの既定) |
|---|---|---|
| 1. パーティションがある場合 | `growpart /dev/nvme0n1 1` | 同じ |
| 2. ファイルシステム | `resize2fs /dev/nvme0n1p1` | `xfs_growfs /` |

## 5. マウントと `/etc/fstab`

```bash
sudo mkdir -p /mnt/data
echo 'tmpfs /mnt/data tmpfs size=10M 0 0' | sudo tee -a /etc/fstab
sudo findmnt --verify || true
sudo mount /mnt/data
findmnt /mnt/data
df -h /mnt/data
```

| 列 | 例 | 意味 |
|---|---|---|
| 1 | `UUID=...` | 対象 |
| 2 | `/mnt/data` | マウント先 |
| 3 | `ext4` | 種類 |
| 4 | `defaults,nofail` | オプション |
| 5, 6 | `0 2` | dumpの対象か、起動時の検査の順番 |

EC2では、デバイス名 (`/dev/nvme1n1`) は再起動で変わることがあるので `UUID=` で書きます。
`nofail` を付けると、ボリュームがなくても起動を続けます。`fstab` のミスで起動できなくなるのを防げます。
編集後は再起動の前に、`sudo findmnt --verify` と `sudo mount -a` で確認します。

## 壊して直す

### 容量不足

```bash
dd if=/dev/zero of=/mnt/data/big bs=1M count=20 || true    # No space left on device
df -h /mnt/data                                            # 100%
du -ah /mnt/data | sort -h | tail -n 5                     # 大きいものを探す
rm /mnt/data/big
sudo mount -o remount,size=20M /mnt/data                   # 領域を増やす
df -h /mnt/data
```

`df` に空きがあるのに `No space left on device` となる場合は、小さなファイルが多すぎて、iノードが尽きた可能性があります。`df -i` で確認します。

### 消したのに空かない

```bash
dd if=/dev/zero of=/mnt/data/app.log bs=1M count=15 status=none
tail -f /mnt/data/app.log >/dev/null &
sleep 1
rm /mnt/data/app.log
df -h /mnt/data                                 # 減っていない
ls -l /proc/$!/fd | grep deleted                # 開いたままのファイル
kill $!
sleep 1
df -h /mnt/data                                 # 空いた
```

プロセスが開いている間は、ファイルを消しても領域は解放されません。ログファイルを消したときによく起こります。

### アンマウントできない

```bash
cd /mnt/data
sudo umount /mnt/data || true    # target is busy
cd ~
sudo umount /mnt/data
```

自分のシェルがその中にいたことが原因です。ほかのプロセスが使っている場合は `sudo fuser -vm /mnt/data` で探します。

## 確認問題

1. EBSを100GBから200GBに増やしたのに、`df` が100GBのままです。何が足りませんか。
2. `fstab` にデバイス名ではなくUUIDを書くのはなぜですか。
3. `du` の合計より `df` の使用量がずっと大きいとき、何を疑いますか。

<details>
<summary>答え</summary>

1. パーティションの拡張 (`growpart`) と、ファイルシステムの拡張 (`resize2fs` または `xfs_growfs`)。
2. デバイス名は接続の順番などで変わることがあるから。
3. 削除済みでも、プロセスが開いたままのファイル。該当のプロセスを再起動すると解放される。

</details>

## 片付け

```bash
sudo sed -i '\|/mnt/data|d' /etc/fstab
sudo rmdir /mnt/data
rm ~/disk.img ~/fs.img ~/hello.txt
```
