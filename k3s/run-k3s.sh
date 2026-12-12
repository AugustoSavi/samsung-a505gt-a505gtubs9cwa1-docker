#!/data/data/com.termux/files/usr/bin/bash
# Inicia o k3s nativo no Android. Rode como root (o Termux:Boot faz isso).
#   su -c /data/k3s/run-k3s.sh
set -u

export PATH=/data/data/com.termux/files/usr/bin:/system/bin:/system/xbin:$PATH

K3S=/data/k3s/bin/k3s
DATA=/data/k3s/var/lib/rancher/k3s
KUBECONFIG_FILE=/data/k3s/kubeconfig.yaml
LOG=/data/k3s/k3s.log
PIDFILE=/data/k3s/k3s.pid

# /dev/shm nao existe no Android; runc/containerd precisam dele.
mkdir -p /dev/shm
mountpoint -q /dev/shm || mount -t tmpfs -o mode=1777 tmpfs /dev/shm

# O containerd/cgroups descobre os controladores assumindo uma hierarquia unica
# no diretorio pai do primeiro mount cgroup. No Android o primeiro e /dev/blkio,
# entao ele procura /dev/memory, /dev/cpu, etc. /dev e tmpfs: recria no boot.
for c in blkio cpu cpuacct cpuset devices freezer memory pids; do
  if [ -d "/sys/fs/cgroup/$c" ] && [ ! -e "/dev/$c" ]; then
    ln -s "/sys/fs/cgroup/$c" "/dev/$c"
  fi
done

# Arquivos que o Android nao fornece nos caminhos esperados pelo k3s.
ensure_rootfs_files() {
  need_rw=0
  [ -e /etc/rancher ] || need_rw=1
  [ -e /etc/resolv.conf ] || need_rw=1
  [ -e /etc/machine-id ] || need_rw=1
  [ -e /etc/ssl/certs/ca-certificates.crt ] || need_rw=1
  [ -e /etc/ssl/cert.pem ] || need_rw=1
  [ "$need_rw" = 1 ] || return 0

  mount -o remount,rw / 2>/dev/null || true
  mkdir -p /etc/ssl/certs
  [ -e /etc/rancher ] || ln -sfn /data/k3s/etc/rancher /etc/rancher
  [ -e /etc/resolv.conf ] || printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > /etc/resolv.conf
  [ -e /etc/machine-id ] || cat /proc/sys/kernel/random/uuid | tr -d '\n' > /etc/machine-id
  if [ ! -e /etc/ssl/certs/ca-certificates.crt ] || [ ! -e /etc/ssl/cert.pem ]; then
    if [ -s /data/data/com.termux/files/usr/etc/tls/cert.pem ]; then
      # bundle PEM do Termux (Mozilla); e o formato que o containerd/Go le
      cp /data/data/com.termux/files/usr/etc/tls/cert.pem /etc/ssl/certs/ca-certificates.crt
      cp /data/data/com.termux/files/usr/etc/tls/cert.pem /etc/ssl/cert.pem
    elif command -v openssl >/dev/null 2>&1; then
      # /system/etc/security/cacerts guarda certificados DER
      : > /etc/ssl/certs/ca-certificates.crt
      for f in /system/etc/security/cacerts/*; do
        openssl x509 -inform DER -in "$f" -outform PEM >> /etc/ssl/certs/ca-certificates.crt 2>/dev/null || true
      done
      cp /etc/ssl/certs/ca-certificates.crt /etc/ssl/cert.pem
    else
      echo "AVISO: CA bundle ausente; instale o pacote ca-certificates no Termux" >&2
    fi
  fi
  mount -o remount,ro / 2>/dev/null || true
}
ensure_rootfs_files

# O k3s escreve o kubeconfig fora de /etc/rancher; deixa o caminho padrao
# apontando para ele (o k3s criava um link circular quando os dois coincidiam).
mkdir -p /data/k3s/etc/rancher/k3s
if [ "$(readlink /data/k3s/etc/rancher/k3s/k3s.yaml 2>/dev/null)" != "$KUBECONFIG_FILE" ]; then
  rm -f /data/k3s/etc/rancher/k3s/k3s.yaml
  ln -s "$KUBECONFIG_FILE" /data/k3s/etc/rancher/k3s/k3s.yaml
fi

ulimit -n 1048576 2>/dev/null || true

# O Termux roda dentro de /apps; o k3s exige o controlador memory e o kubelet
# precisa criar seus proprios cgroups. Move o processo para a raiz de cada um.
for d in /sys/fs/cgroup/*; do
  if [ -w "$d/cgroup.procs" ]; then
    echo $$ > "$d/cgroup.procs" 2>/dev/null || true
  fi
done

# Reaplica as regras do Android agora e a cada 60s (o netd pode apaga-las).
/data/k3s/netfix.sh >/dev/null 2>&1 || true
watcher_pid=$(pgrep -f '/data/k3s/netfix-watch.sh' 2>/dev/null | head -n1)
if [ -z "$watcher_pid" ]; then
  setsid /data/k3s/netfix-watch.sh </dev/null >/dev/null 2>&1 &
  watcher_pid=$!
fi
echo "$watcher_pid" > /data/k3s/netfix.pid

# Depois de um reboot os PIDs se repetem: procura pelo cmdline, nao pelo pidfile.
k3s_pid=$(pgrep -f '^/data/k3s/bin/k3s server' 2>/dev/null | head -n1)
if [ -n "$k3s_pid" ]; then
  echo "$k3s_pid" > "$PIDFILE"
  echo "k3s ja esta rodando (pid $k3s_pid)"
  exit 0
fi

# Usa o IP atual do Wi-Fi; o roteador deve reservar sempre o mesmo endereco.
NODE_IP=$(ip -4 -o addr show wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
[ -n "$NODE_IP" ] || NODE_IP=192.168.10.3

rm -f "$LOG"
setsid "$K3S" server \
  --data-dir "$DATA" \
  --write-kubeconfig "$KUBECONFIG_FILE" \
  --write-kubeconfig-mode 644 \
  --node-name a50 \
  --node-ip "$NODE_IP" \
  --tls-san "$NODE_IP" \
  --flannel-iface wlan0 \
  --flannel-backend host-gw \
  --disable traefik --disable servicelb --disable metrics-server --disable gateway-api-crd \
  --prefer-bundled-bin \
  --snapshotter native \
  --kubelet-arg=fail-cgroupv1=false \
  --kubelet-arg=cgroup-driver=cgroupfs \
  --kubelet-arg=root-dir=/data/k3s/var/lib/kubelet \
  --kubelet-arg=volume-plugin-dir=/data/k3s/var/lib/kubelet/plugins \
  --kubelet-arg='eviction-hard=memory.available<100Mi' \
  --kubelet-arg=image-gc-high-threshold=85 \
  --kubelet-arg=image-gc-low-threshold=70 \
  >>"$LOG" 2>&1 </dev/null &
echo $! > "$PIDFILE"
echo "k3s iniciado (pid $!)"
