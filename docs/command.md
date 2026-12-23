# # command.md

- ビット演算
  * `echo $((10 & 1))`
  * `echo $((~10))`
- 進数の変換
  * echo "obase=2; 10" | bc
  * echo "ibase=1010; 2" | bc
- ランダム数生成
  * shuf -i 1-100 -n 5
  * shuf -i 1-185 -n 10 | paste -sd, | echo "{$(sed 's/,/, /g')}"
- xclip -sel cでコピー
- teeの使い方
  * `bash foo.sh > >(tee foo_stdout.log) 2> >(tee foo_stderr.log >&2)`
  * `tee file`は画面（stdout）に表示しながらファイルに保存
  * `tee -a file`は画面に表示しながらファイルに追記
  * `tee file1 file2`は複数ファイルに同時保存
  * `tee` はデフォルトで標準出力に書き出す
  * `tee file >&2` はstderrを維持したいときにする
- findオプション
  * `find . -type d -name ".git" -prune -o -type f -a \( -name "file*.h" -o -name "file*.c" \) -print`
  * `find . -type d -name ".git" -prune -o -type f -a -name "*.h" -exec wc {} \+`
  * `find . -name "*.rs" | xargs wc | sort -n | awk '$1 >= 1000 && $2 != "total" { sum += $1 } END { print sum }'`
	+ find . -maxdepth 1 -type f ! -name "*test.go" -exec wc -l {} +
- gitオプション
  * git log --reverse --oneline --all
