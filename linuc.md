# # linuc101.md

- systemdのターゲット操作(get-default、default.targetの差し替え、rescue、isolate、メンテナンスモードからの復帰)
- マウントと/etc/fstab(mount, umountのオプション、fstabの各フィールド、userオプション、/proc/mounts、busyの原因)
- テキスト処理コマンドのオプション(sedの置換、head -c、od、uniq -u, -d、cut -d, -c)
- 変数を表示・操作するコマンドの違い(set、declare、env、printenv、unset)
- パーミッションと所有者(SUID, SGID スティッキービット、chown, chgrpでのグループ変更)
- ファイルを探すコマンドの使い分け(which、whereis、locate)
- 圧縮・アーカイブのオプション(gzip -d, -c、tar -t, -c, -v 標準入力の-)
- Debian系パッケージ管理(dpkg -L, -r dpkg-reconfigure、apt-getのupgrade, dist-upgrade、apt-cache show, search)
- RPM系パッケージ管理(rpm -F, -U、yum info, search, deplist、/etc/yum.conf、/etc/yum.repos.d、yum localinstall)
- tr、split、sedの&(trは標準入力のみ、-d, -s、splitの出力ファイル名)
- 正規表現とワイルドカードの違い(.と?、[^b]と[!b]、*の意味)
- umaskの計算(ファイル666、ディレクトリ777から落とす)
- killのデフォルトシグナル、shutdownの時間指定

## ## Linuxのインストールと仮想マシン・コンテナ利用

### ### systemd とターゲット操作

| やりたいこと | コマンド |
| --- | --- |
| 次回起動時のターゲットを確認 | `systemctl get-default` |
| 次回起動時のターゲットを変更 | `systemctl set-default graphical.target`(または `/etc/systemd/system/default.target` を消して `graphical.target` へのシンボリックリンクを張る) |
| 今すぐレスキューモードへ | `systemctl rescue` または `systemctl isolate rescue.target` |
| メンテナンス(シングルユーザー)から通常へ戻る | `Ctrl+D`、`systemctl default`、`systemctl reboot` |
| Unitの種類で絞り込む | `systemctl -t service` など(`-t` = `--type`) |

- `isolate` は「今のUnitを停止して指定のUnitだけを起動」する
- メンテナンス用ターゲットは `rescue.target` = `runlevel1.target`(さらに最小限なのは `emergency.target`)
- default.target の実体は`/etc/systemd/system/default.target`(シンボリックリンク)
- systemd の特徴は Unit単位で管理、 並列起動で高速、 cgroups でプロセスのリソース管理
  * 「スクリプトで順番に実行」は SysVinit の特徴

### ### kill

- シグナル省略は TERM(15)になる
  * `kill 1234` = `kill -15 1234` = `kill -s TERM 1234`

| 番号 | 名前 | 意味 |
| --- | --- | --- |
| 1 | HUP | 端末切断。デーモンでは設定再読み込みに使われる |
| 2 | INT | Ctrl+C |
| 9 | KILL | 強制終了(捕捉不可) |
| 15 | TERM | デフォルト。後始末して終了 |
| 18 | CONT | 停止プロセスの再開 |
| 19 | STOP | 一時停止(捕捉不可) |
| 20 | TSTP | Ctrl+Z |

### ### shutdown

- 時間省略時は 1分後(`shutdown` = `shutdown 1` = `shutdown -h +1`)
- 即時は `now`。`+` なしの数字も分指定として出題される(`shutdown 60`)
- `shutdown -1` のようなマイナス指定は不可

### ### ps

- `a` 他ユーザーのプロセスも
- `x` 端末を持たないプロセス(デーモン)も
	* `ax` 全部
- `-e` 全部
- `-f` 完全フォーマット
  * `-ef` 全部を完全フォーマット
- `f` ツリー表示
- `ww` 幅を制限せず全部表示
- BSD形式(`-`なし)とUNIX形式(`-`あり)の違いに注意

### ### VMとコンテナ

- 仮想マシンは複数OSを共存できる、他の物理マシンへ移行しやすい
- コンテナは起動・停止が速い、セキュリティはホストOSに依存

### ### ssh

- `ssh ユーザ名@ホスト名` でアクセス
- `logout`
- `exit` で切断
- サーバ設定は `/etc/ssh/sshd_config`
- クライアント設定は `/etc/ssh/ssh_config`
- ホスト鍵は `/etc/ssh/ssh_host__key`

## ## ファイル・ディレクトリの操作と管理 

### ### パーミッションと所有者

#### #### 特殊パーミッション
  
| 名前 | 数値 | 記号 | ls表示 | 例 |
| --- | --- | --- | --- | --- |
| SUID | 4000 | `u+s` | `rws------` | /usr/bin/passwd |
| SGID | 2000 | `g+s` | `---rws---` | (ディレクトリの場合は、中のファイルがグループを継承) |
| スティッキー | 1000 | `+t` | `------rwt` | /tmp |

#### #### umask
  
- ファイルは 666、ディレクトリは 777 から umask のビットを落とす
	* umask 0037 → ファイル 640(rw-r-----)、ディレクトリ 740(rwxr-----)
- ファイルには最初から実行権がないので、umask で実行権が付くことはない

### ### 所有者・グループの変更
  
- `chown user file`、`chown user:group file`
- グループだけ変更は `chown :group file`、`chown .group file`、`chgrp group file`
- ディレクトリは実行権があると `cd` できる
- ハードリンクはすべて削除されると実体も削除される
  * リンクの種類は `ls -i`(inode)や `ls -l` で確認
- シンボリックリンクの順番は `ln -s リンク元 リンク先`

### ### ファイルを探すコマンド

| コマンド | 内容 |
| --- | --- |
| `which` | PATH からコマンドを探し、最初に見つかったパスを表示 |
| `whereis` | コマンドのバイナリ・マニュアル・ソースの場所 |
| `locate` | データベース(updatedb で更新)からパターンに合うファイルを検索 |
| `find` | 実際にディレクトリを走査して検索 |

- `whichis`、`where` というコマンドは存在しない(ひっかけ)

## ## GNUとUnixのコマンド

### ### リダイレクト

- `>` は出力先を変更する（デフォルトはstdout）
- `>>` は出力先のファイルに追記する
- `2>` はstderrの出力先を変更する
- `2>>` はstderrをファイルに追記する
- `&` は後ろの数字がファイル名ではなくFD番号であることを示す
- `>&2`（`1>&2`の省略形）はstdoutの出力先をstderrに変更する
- `2>&1` はstderrの出力先をstdoutと同じ出力先に変更する

### ### テキスト処理コマンドのオプション

| コマンド | 要点 |
| --- | --- |
| `head -c N` | 先頭Nバイト(`-n` は行数) |
| `od` | デフォルトで8進数表示(`-t o` は省略可)。`-t x` で16進。オプションなしで実行可能 |
| `uniq -u`, `-d` | 重複していない行のみ。 重複している行のみ(隣接行のみ比較なので通常 `sort` と併用)。オプションなしで実行可能 |
| `cut -d`, `-c`, `-f` | 区切り文字、 文字位置、 フィールド。オプション必須 |
| `split -500 file hoge` | 500行ごとに `hogeaa`、`hogeab`…。省略時は1000行、接頭辞 `x` splitはオプションなしで実行可能 |
| `tr` | 標準入力のみ(`tr a b file` は不可 → `tr a b < file`)。`-d` 削除、`-s` 連続を1つに。`[:upper:]` などの文字クラス可。オプション必須 |
| `sed 's`, `a`, `b` | 各行の最初の1つだけ置換。`g` で全部、`i`(`I`) で大小区別なし |
| `sed` の `&` | マッチした文字列そのもの。 `echo 0234 | sed 's/234/1&5/'` → `012345` |
| `gzip` | オプションなしで圧縮(元ファイルは消える)、`-d` 展開、`-c` 標準出力へ(元を残す) |
| `tar` | `c` 作成、`t` 一覧、`x` アーカイブからファイルを取り出す、`v` 詳細、`f` ファイル指定、`z` gzip, `j` bzip2, `J` xz |
| vim `p`, `P` | カーソルの後(右・下)に貼り付け。 前(左・上)に貼り付け |
| `touch` | `-a` アクセス時刻、`-m` 修正時刻、 `-t` 時刻指定 |

### ### 正規表現とワイルドカード(グロブ)の違い

| 意味 | ワイルドカード | 正規表現 |
| --- | --- | --- |
| 任意の1文字 | `?` | `.` |
| 任意の文字列 | `` | `.` |
| 直前の文字の0回以上の繰り返し | ― | `` |
| ～以外の1文字 | `[!abc]` | `[^abc]` |
| 行頭, 行末 | ― | `^`, `$` |

- `[xyz].txt`(グロブ)は「x.txt」のような1文字のファイル名にしか一致しない
	* `a.[^b]d` → abcd、abdd、aacd に一致し、abd、baad に不一致
- 正規表現はパターンに合致するものが全て抽出される

### ### 環境変数を操作するコマンド

| コマンド | 表示対象 |
| --- | --- |
| `set` | シェル変数 + 環境変数(すべて) |
| `declare` | シェル変数 + 環境変数(すべて) |
| `env` | 環境変数(すべて) |
| `printenv [名前]` | 環境変数(指定したもの or すべて) |
| `unset 名前` | 変数を削除。`$` を付けない |

- `export` でシェル変数を環境変数に反映
- `. script.sh`、 `source script.sh` で現在のシェルで実行
- ヒアドキュメント `cat << FOO` は、`FOO` だけの行が来るまで入力を受け付ける

## ## リポジトリとパッケージ管理

### ### Debian系(dpkg, apt)
                      
| コマンド | 内容 |
| --- | --- |
| `dpkg -l` | インストール済みパッケージの一覧 |
| `dpkg -L pkg` | パッケージがインストールしたファイルの一覧 |
| `dpkg -r pkg` | 削除(設定ファイルは残す) |
| `dpkg -P pkg` | 設定ファイルも含めて完全削除 |
| `dpkg-reconfigure pkg` | インストール時と同じように再設定 |
| `apt-get upgrade` | 削除・新規追加をせずに更新できるものだけ更新 |
| `apt-get dist-upgrade` | 依存関係の変化も含めてシステム全体を更新 |
| `apt-cache show`, `search` | パッケージ情報の表示、 キーワード検索 |

### ### RPM系(rpm, yum)
                      
| コマンド | 内容 |
| --- | --- |
| `rpm -U` | アップグレード。なければインストールする |
| `rpm -F` | アップグレード。なければインストールしない |
| `yum info`, `search` | 詳細情報、 キーワード検索 |
| `yum deplist pkg` | 依存しているパッケージの一覧 |
| `yum localinstall file.rpm` | ローカルの .rpm をインストール(`yum install file.rpm` でも可) |
| `yumdownloader` | インストール済みパッケージのダウンロード |

- 設定ファイルは `/etc/yum.conf`
- リポジトリ設定は `/etc/yum.repos.d/.repo`

## ## ハードウェア、ディスク、パーミッション、ファイルシステム

- カーネルモジュールは`modprobe` で依存関係を考慮してロード(`-r` でアンロード)、確認は `lsmod`, `cat /proc/modules`
- udev の設定は `/etc/udev/rules.d`
- `fdisk` の `t` はパーティションタイプ(システムID)の変更
- GPTは 基本パーティション128個、最大 8ZiB、UEFI で起動。UEFI は 2TB 超のディスクから起動可・GUI・セキュアブート対応
- FHSは そのホストだけで使う全ユーザー向けプログラムは `/usr/local/bin`(`/usr/bin` はディストリのパッケージ用)
- `/proc` は仮想FS。`ls` だとサイズ0、`wc` だと実際のデータ量
- 長期保存に向くのは磁気テープ(HDD・SSD・USBメモリは不向き)。SSD・USBメモリには機械的故障がない
- `-` で始まるファイル名を扱うときは、パスを付ける(`./-foo`)か `--` を使う

### ### mount, umount
  
- `mount`(引数なし)→ 現在のマウント状況。一般ユーザーでも実行できる
- `mount -a` → fstab の全エントリをマウント
  * `-t` 種類指定
	* `-o` オプション指定
- `mount /mnt/cdrom /dev/hdc` は順序が逆なので不可(デバイス → マウントポイントが正しい)
- !! `umount -a` → /etc/mtab の全エントリをアンマウント
  * `-t` 種類指定
- busy の原因は プロセスが使用中かユーザーがそのディレクトリにいる
- 現在のマウント状況の確認
  * `mount`、`cat /proc/mounts`、`cat /proc/self/mounts`
  * `/proc/mounts` は `/proc/self/mounts` へのシンボリックリンク
  * `/etc/fstab` は 設定 なので現在の状態ではない

### ### /etc/fstab

- スワップもfstab に書けば起動時に自動で有効になる
- fstab にあれば デバイスかマウントポイントの片方だけ でマウント可(`mount /mnt/cdrom`、`mount /dev/hdc`)

#### #### fstabのフィールド

`<デバイス> <マウントポイント> <種類> <オプション> <dump> <pass>`

- `dump` は、1=バックアップ対象、0=対象外
- `pass` は、起動時の fsck の順序。0=チェックしない、1=ルート、2=それ以外
- オプション
  * `user` は一般ユーザーがマウント可、アンマウントはマウントした本人のみ
  * `users` は誰でもアンマウント可
  * `noauto` は `mount -a` で自動マウントしない
