# # template.md

## ## path

```bash
path_append() {
  case ":$PATH:" in
    *":$1:"*) ;;
    *) PATH="${PATH:+$PATH:}$1" ;;
  esac
}

path_prepend() {
  case ":$PATH:" in
    *":$1:"*) ;;
    *) PATH="$1${PATH:+:$PATH}" ;;
  esac
}
```

## ## apt package upgrade script

```bash
#!/bin/bash
set -e

. /etc/os-release

if [ "$ID" == "ubuntu" ]; then
  echo "--- 1. APT Update & Upgrade ---"
  sudo apt update && sudo apt upgrade -y && sudo apt autoremove -y

  echo "Waiting for system to settle..."
  sleep 5

  sudo systemctl restart snapd.socket

  echo "--- 2. Snap Refresh ---"
  sudo snap refresh

  echo "--- All updates completed! ---"
else
  echo "not ubuntu" >&2
  exit 1
fi
```
