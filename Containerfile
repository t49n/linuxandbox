# 使い方は README.md を参照 (make build / make bash)
FROM registry.fedoraproject.org/fedora:45

ENV container=podman

RUN dnf -y update && \
    dnf -y install \
      bash bash-completion coreutils util-linux procps-ng iproute iputils \
      glibc-langpack-ja \
      openssh-server openssh-clients sudo passwd shadow-utils \
      systemd systemd-libs systemd-resolved \
      e2fsprogs \
      NetworkManager \
      nginx haproxy httpd \
      mariadb-server mariadb \
      postgresql-server postgresql \
      valkey valkey-compat-redis \
      cronie crontabs logrotate \
      htop sysstat \
      firewalld nftables iptables \
      bind bind-utils \
      rsync rclone openssl \
      python3 python3-pip \
      podman ansible-core \
      vim-minimal less tar gzip unzip which findutils \
      git \
      acl \
      wget curl \
      hostname \
      tcpdump \
    && dnf clean all

# ロケールは glibc-langpack-ja の導入後に設定する
ENV LANG=ja_JP.UTF-8
ENV LC_ALL=ja_JP.UTF-8
# SSH ログインには ENV が引き継がれないため locale.conf にも書く
RUN echo 'LANG=ja_JP.UTF-8' > /etc/locale.conf

RUN useradd -m -s /bin/bash learner && \
    echo 'learner:learner' | chpasswd && \
    echo 'root:root' | chpasswd && \
    usermod -aG wheel learner && \
    echo '%wheel ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/wheel-nopasswd && \
    chmod 440 /etc/sudoers.d/wheel-nopasswd

# sshd -t で設定ミスをビルド時に検出する
RUN ssh-keygen -A && \
    sed -i -E \
      -e 's/^#?PermitRootLogin.*/PermitRootLogin yes/' \
      -e 's/^#?PasswordAuthentication.*/PasswordAuthentication yes/' \
      -e 's/^#?PubkeyAuthentication.*/PubkeyAuthentication yes/' \
      /etc/ssh/sshd_config && \
    sshd -t

# nginx (80番) と同時に起動できるよう httpd は 8080 番にする
RUN sed -i 's/^Listen 80$/Listen 8080/' /etc/httpd/conf/httpd.conf && \
    httpd -t

RUN systemctl preset-all || true

WORKDIR /work

VOLUME ["/work"]

EXPOSE 22 80 443 3306 5432 6379 8080

CMD ["/sbin/init"]
