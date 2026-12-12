#!/data/data/com.termux/files/usr/bin/bash
# Reaplica as regras de rede que o Android (netd) nao cria para a rede de pods.
# Rode como root. E idempotente e chamado pelo run-k3s.sh e pelo watcher.
set -u

POD_CIDR=10.42.0.0/16
NODE_IF=wlan0

# 1) O Android termina a policy routing com "unreachable" e nao consulta a
#    tabela main para o trafego dos pods. Sem estas regras o pod nao alcanca
#    nem o gateway 10.42.0.1, nem a internet.
ip rule add pref 18000 from "$POD_CIDR" lookup main 2>/dev/null || true
ip rule add pref 18001 from "$POD_CIDR" lookup "$NODE_IF" 2>/dev/null || true
ip rule add pref 18002 to "$POD_CIDR" lookup main 2>/dev/null || true

# 2) A cadeia tetherctrl_FORWARD do Android tem um DROP incondicional antes do
#    FLANNEL-FWD. Libera a rede de pods no topo do FORWARD.
iptables -C FORWARD -s "$POD_CIDR" -j ACCEPT 2>/dev/null ||
  iptables -I FORWARD 1 -s "$POD_CIDR" -j ACCEPT
iptables -C FORWARD -d "$POD_CIDR" -j ACCEPT 2>/dev/null ||
  iptables -I FORWARD 2 -d "$POD_CIDR" -j ACCEPT
