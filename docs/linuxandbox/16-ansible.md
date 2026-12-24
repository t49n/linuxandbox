# 16. 構成管理 (CloudFormation / Terraform)

手作業のコマンドをコードにして、何度でも同じ状態を作れるようにします。

## 学ぶこと

- 冪等性: 何度実行しても同じ結果になること
- 実行前の差分の確認
- 変数、ハンドラー、テンプレート

## AWSとの対応

| | CloudFormation / Terraform | Ansible |
|---|---|---|
| 主な対象 | AWSのリソース (VPC、EC2) | OSの中 (パッケージ、設定ファイル) |
| 差分の確認 | 変更セット / `terraform plan` | `--check --diff` |
| 状態の記録 | スタック / stateファイル | 持たない。毎回、対象を調べる |
| 設定から消したもの | 削除される | **残る** (削除するタスクを書く) |

実務では、Terraformでサーバーを作り、Ansibleで中を設定する、という組み合わせもよく使われます。

## 1. 最初のプレイブック

```bash
mkdir -p ~/ansible
cat > ~/ansible/site.yml <<'EOF'
- hosts: localhost
  connection: local
  become: true
  vars:
    page_message: deployed by ansible
  tasks:
    - name: ページを置く
      ansible.builtin.copy:
        content: "{{ page_message }}\n"
        dest: /usr/share/nginx/html/ansible.txt
        mode: "0644"

    - name: nginxの設定を置く
      ansible.builtin.copy:
        content: |
          location = /health {
              return 200 "ok\n";
          }
        dest: /etc/nginx/default.d/health.conf
        mode: "0644"
      notify: nginxを再読み込みする

    - name: nginxを起動する
      ansible.builtin.systemd_service:
        name: nginx
        state: started

  handlers:
    - name: nginxを再読み込みする
      ansible.builtin.systemd_service:
        name: nginx
        state: reloaded
EOF
cd ~/ansible
ansible-playbook --syntax-check site.yml
```

`provided hosts list is empty` という警告は、対象サーバーの一覧を用意していないためで、`localhost` だけなら問題ありません。

- `become: true`: `sudo` で実行する
- `notify` と `handlers`: 設定が**変わったときだけ**、最後に1回再読み込みする

## 2. 確認してから適用する

```bash
sudo systemctl start nginx
ansible-playbook --check --diff site.yml    # 変更せずに差分だけ見る
ansible-playbook site.yml
sleep 1
curl http://localhost/ansible.txt
curl http://localhost/health
```

## 3. 冪等性を確かめる

```bash
ansible-playbook site.yml | tail -n 2
```

```text
localhost : ok=4  changed=0  unreachable=0  failed=0 ...
```

すでに目的の状態なので、何も変更されません。「コマンドを順番に実行する」のではなく、「あるべき状態を書く」からです。

シェルスクリプトの `echo 'x' >> file` は、実行するたびに行が増えます。Ansibleでも `command` や `shell` モジュールは同じ問題を持つので、専用のモジュールを優先します。

## 4. 手作業の変更を見つけて戻す

```bash
echo 'edited by hand' | sudo tee /usr/share/nginx/html/ansible.txt
ansible-playbook --check --diff site.yml    # 差分が出る
ansible-playbook site.yml
curl http://localhost/ansible.txt           # 元に戻った
```

コードと実際の状態のずれをドリフトと呼びます。CloudFormationにもドリフト検出の機能があります。

## 5. 変数で切り替える

```bash
ansible-playbook site.yml -e '{"page_message": "hello staging"}'
curl http://localhost/ansible.txt
```

空白を含む値は、このようにJSONで渡します。`-e page_message='hello staging'` と書くと、空白で区切られて `hello` だけになります。

本番と検証環境で同じプレイブックを使い、違いだけを変数にします。CloudFormationのパラメータに相当します。

## 6. テンプレートと繰り返し

```bash
cat > ~/ansible/index.html.j2 <<'EOF'
<h1>{{ ansible_facts['hostname'] }}</h1>
<ul>
{% for m in members %}
  <li>{{ m }}</li>
{% endfor %}
</ul>
EOF
cat > ~/ansible/template.yml <<'EOF'
- hosts: localhost
  connection: local
  become: true
  vars:
    members: [alice, bob]
  tasks:
    - name: ユーザーを作る
      ansible.builtin.user:
        name: "{{ item }}"
        state: present
      loop: "{{ members }}"

    - name: ページを作る
      ansible.builtin.template:
        src: index.html.j2
        dest: /usr/share/nginx/html/members.html
        mode: "0644"
EOF
ansible-playbook template.yml
curl http://localhost/members.html
```

`ansible_facts` には、実行前に自動で集めた対象サーバーの情報が入っています。中身は `ansible localhost -m ansible.builtin.setup` で見られます。

## 壊して直す

壊れたnginxの設定を配ってしまう例です。

```bash
cat > ~/ansible/bad.yml <<'EOF'
- hosts: localhost
  connection: local
  become: true
  tasks:
    - name: 壊れた設定を置く
      ansible.builtin.copy:
        content: "location /bad {\n"
        dest: /etc/nginx/default.d/bad.conf
        mode: "0644"

    - name: 文法を確認する
      ansible.builtin.command: nginx -t
      changed_when: false

    - name: nginxを再読み込みする
      ansible.builtin.systemd_service:
        name: nginx
        state: reloaded
EOF
ansible-playbook bad.yml || true
curl http://localhost/health         # 動き続けている
```

「文法を確認する」で失敗し、その後の再読み込みは実行されません。ただし、**壊れたファイルは残っています**。Ansibleは、CloudFormationのように自動で元に戻しません。

```bash
sudo nginx -t || true
sudo rm /etc/nginx/default.d/bad.conf
sudo nginx -t
```

試してみよう: `block` と `rescue` を使い、失敗したら `bad.conf` を消すようにする。

## 確認問題

1. `changed=0` は失敗ですか。
2. プレイブックから「ページを置く」タスクを消して実行すると、`ansible.txt` は消えますか。
3. 設定ファイルが変わったときだけサービスを再読み込みするには、何を使いますか。

<details>
<summary>答え</summary>

1. 失敗ではない。すでに目的の状態だったという意味。
2. 消えない。`ansible.builtin.file` で `state: absent` を指定するタスクを書く。
3. `notify` と `handlers`。

</details>

## 片付け

```bash
cd ~
sudo rm /usr/share/nginx/html/ansible.txt /usr/share/nginx/html/members.html /etc/nginx/default.d/health.conf
sudo userdel -r alice
sudo userdel -r bob
sudo systemctl stop nginx
rm -r ~/ansible
```
