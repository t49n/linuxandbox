IMAGE     := linuxandbox
CONTAINER := lab
NETWORK   := lab-net
SSH_PORT  ?= 2222
HTTP_PORT ?= 8080

.DEFAULT_GOAL := help
.PHONY: help build bash

build: ## コンテナイメージをビルドする
	podman build -t $(IMAGE) -f Containerfile .

bash: ## コンテナに入る (未作成・停止中なら自動で起動する)
	@podman image exists $(IMAGE) || { echo "イメージがありません。先に make build を実行してください"; exit 1; }
	@podman network exists $(NETWORK) || podman network create $(NETWORK) >/dev/null
	@if podman container exists $(CONTAINER); then \
	  podman start $(CONTAINER) >/dev/null; \
	else \
	  podman run -d --name $(CONTAINER) --hostname $(CONTAINER) \
	    --systemd=always \
	    --network $(NETWORK) \
	    --cap-add=NET_ADMIN,NET_RAW,SYS_ADMIN \
	    --userns=keep-id:uid=1000,gid=1000 --user 0 \
	    -p 127.0.0.1:$(SSH_PORT):22 -p 127.0.0.1:$(HTTP_PORT):80 \
	    -v "$(CURDIR)":/work \
	    $(IMAGE) >/dev/null; \
	fi
	@# 起動直後はD-Busがまだなく --wait が失敗するため、接続できるまで待つ
	@for i in $$(seq 60); do \
	  podman exec $(CONTAINER) test -S /run/dbus/system_bus_socket && break; \
	  sleep 0.5; \
	done
	@podman exec $(CONTAINER) systemctl is-system-running --wait >/dev/null || true
	@podman exec -it --user learner --workdir /work $(CONTAINER) bash

stop: ## コンテナ停止
	podman stop lab

delete: ## コンテナ削除
	podman rm -f lab

help: ## ヘルプを表示
	@grep -E '^[a-z]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  make %-8s %s\n", $$1, $$2}'
