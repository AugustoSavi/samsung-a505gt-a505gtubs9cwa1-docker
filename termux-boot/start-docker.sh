#!/data/data/com.termux/files/usr/bin/bash
# Inicia o dockerd no Termux/Android. Rode como root:
#   su -c /data/data/com.termux/files/home/start-docker.sh

set -u

HOME_DIR=/data/data/com.termux/files/home
PREFIX=/data/data/com.termux/files/usr
SOCK="$PREFIX/var/run/docker.sock"
LOG="$HOME_DIR/dockerd.log"
DOCKER="$PREFIX/bin/docker"

export HOME="$HOME_DIR"
export PATH="$PREFIX/bin:$PATH"

uid=$(stat -c %u "$HOME_DIR")
gid=$(stat -c %g "$HOME_DIR")

# O socket precisa pertencer ao usuário do Termux e herdar o rótulo SELinux
# do diretório pai (app_data_file). Sem isso, o CLI recebe "permission denied".
fix_socket() {
  [ -S "$SOCK" ] || return 0
  chown "$uid:$gid" "$SOCK" 2>/dev/null || true
  chmod 660 "$SOCK" 2>/dev/null || true
  ctx=$(stat -c %C "$(dirname "$SOCK")" 2>/dev/null || true)
  [ -n "$ctx" ] && chcon "$ctx" "$SOCK" 2>/dev/null || true
}

if [ -S "$SOCK" ] && DOCKER_HOST="unix://$SOCK" "$DOCKER" info >/dev/null 2>&1; then
  fix_socket
  echo "dockerd já está rodando"
  exit 0
fi

pkill -9 dockerd 2>/dev/null || true
pkill -9 containerd 2>/dev/null || true
sleep 1
rm -f /data/docker/run/docker.pid

mkdir -p /data/docker/run /data/docker/lib/docker
mkdir -p /data/docker/monitoring/prometheus-data /data/docker/monitoring/grafana-data
chown 65534:65534 /data/docker/monitoring/prometheus-data 2>/dev/null || true
chown 472:472 /data/docker/monitoring/grafana-data 2>/dev/null || true

setsid "$PREFIX/libexec/dockerd" >>"$LOG" 2>&1 </dev/null &

for _ in $(seq 1 30); do
  [ -S "$SOCK" ] && break
  sleep 1
done

if [ ! -S "$SOCK" ]; then
  echo "dockerd não criou o socket; veja $LOG" >&2
  exit 1
fi

fix_socket

for _ in $(seq 1 15); do
  if DOCKER_HOST="unix://$SOCK" "$DOCKER" info >/dev/null 2>&1; then
    echo "dockerd pronto"
    exit 0
  fi
  sleep 1
done

echo "dockerd iniciou, mas a API ainda não responde; veja $LOG" >&2
exit 1
