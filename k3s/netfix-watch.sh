#!/data/data/com.termux/files/usr/bin/bash
# Loop que reaplica as regras de rede do k3s. O netd pode recriar as cadeias do
# iptables/ip rule quando o Wi-Fi reconecta, derrubando o acesso dos pods.
set -u

while :; do
  /data/k3s/netfix.sh >/dev/null 2>&1
  sleep 60
done
