#!/usr/bin/env bash

# Habilita a saída à internet somente para a rede bridge do Docker do Pi-hole.
# Cria uma tabela de rota exclusiva do Docker, sem alterar as tabelas do Android/Tailscale.
# Uso: sudo ./configurar-rota-android.sh [nome-da-rede-docker]

set -euo pipefail

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Execute como root: sudo $0 [nome-da-rede-docker]" >&2
  exit 2
fi

if [[ $# -gt 1 ]]; then
  echo "Uso: sudo $0 [nome-da-rede-docker]" >&2
  exit 2
fi

for comando in ip docker iptables; do
  if ! command -v "$comando" >/dev/null 2>&1; then
    echo "Erro: o comando '$comando' não foi encontrado." >&2
    exit 2
  fi
done

rede_docker="${1:-pihole_default}"
prioridade_regra=30000
tabela_docker=300
subrede="$(docker network inspect "$rede_docker" --format '{{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null || true)"
id_rede="$(docker network inspect "$rede_docker" --format '{{.Id}}' 2>/dev/null || true)"

if [[ -z "$subrede" ]]; then
  echo "Não foi possível obter a sub-rede da rede Docker '$rede_docker'." >&2
  echo "Inicie o Pi-hole primeiro ou informe a rede correta, por exemplo: sudo $0 pihole_default" >&2
  exit 2
fi

if [[ ${#id_rede} -lt 12 ]]; then
  echo "Não foi possível identificar a interface bridge da rede '$rede_docker'." >&2
  exit 2
fi

interface_bridge="br-${id_rede:0:12}"
if ! ip link show dev "$interface_bridge" >/dev/null 2>&1; then
  echo "A interface bridge '$interface_bridge' não existe." >&2
  exit 2
fi

# O Android normalmente deixa a rota padrão em uma tabela por UID, não em `main`.
# Selecionamos a rota da interface física, ignorando interfaces Docker e VPN.
rota_padrao="$(ip -4 route show table all | awk '
  $1 == "default" {
    gateway = ""; interface = ""
    for (i = 1; i <= NF; i++) {
      if ($i == "via") gateway = $(i + 1)
      if ($i == "dev") interface = $(i + 1)
    }
    if (gateway != "" && interface != "" && interface !~ /^(docker0|br-|tun[0-9]*|tailscale[0-9]*)$/) {
      print gateway, interface
      exit
    }
  }
')"

if [[ -z "$rota_padrao" ]]; then
  echo "Não foi encontrada uma rota padrão IPv4 na interface física." >&2
  echo "Verifique com: ip -4 route show table all" >&2
  exit 2
fi

gateway="${rota_padrao%% *}"
interface="${rota_padrao##* }"

echo "Rede Docker: $rede_docker ($subrede)"
echo "Bridge Docker: $interface_bridge"
echo "Gateway da interface física: $gateway dev $interface"

if ip -4 route show table "$tabela_docker" default | awk -v gateway="$gateway" -v interface="$interface" '
  $1 == "default" {
    tem_gateway = 0; tem_interface = 0
    for (i = 1; i <= NF; i++) {
      if ($i == "via" && $(i + 1) == gateway) tem_gateway = 1
      if ($i == "dev" && $(i + 1) == interface) tem_interface = 1
    }
    if (tem_gateway && tem_interface) found = 1
  }
  END { exit !found }
'; then
  echo "Tabela de rota exclusiva do Docker já está configurada."
else
  ip -4 route replace default via "$gateway" dev "$interface" table "$tabela_docker"
  echo "Rota adicionada na tabela exclusiva $tabela_docker."
fi

if ip -4 rule show | awk -v prioridade="$prioridade_regra:" -v subrede="$subrede" -v tabela="$tabela_docker" '
  $1 == prioridade && $0 ~ ("from " subrede " lookup " tabela) { found = 1 }
  END { exit !found }
'; then
  echo "Regra exclusiva da rede Docker já existe."
elif ip -4 rule show | awk -v prioridade="$prioridade_regra:" '$1 == prioridade { found = 1 } END { exit !found }'; then
  echo "A prioridade $prioridade_regra já é usada por outra regra; não vou substituí-la automaticamente." >&2
  ip -4 rule show | awk -v prioridade="$prioridade_regra:" '$1 == prioridade' >&2
  exit 1
else
  ip -4 rule add pref "$prioridade_regra" from "$subrede" lookup "$tabela_docker"
  echo "Regra adicionada apenas para tráfego originado em $subrede."
fi

if [[ "$(cat /proc/sys/net/ipv4/ip_forward)" != "1" ]]; then
  echo 1 > /proc/sys/net/ipv4/ip_forward
  echo "Encaminhamento IPv4 ativado."
fi

adicionar_regra_iptables() {
  local tabela="$1"
  shift
  local -a argumentos_tabela=()

  if [[ -n "$tabela" ]]; then
    argumentos_tabela=(-t "$tabela")
  fi

  if ! iptables "${argumentos_tabela[@]}" -C "$@" >/dev/null 2>&1; then
    # Regras FORWARD entram no início para não serem alcançadas por uma política DROP.
    if [[ "$1" == "FORWARD" ]]; then
      iptables "${argumentos_tabela[@]}" -I "$1" 1 "${@:2}"
    else
      iptables "${argumentos_tabela[@]}" -A "$@"
    fi
  fi
}

# As regras são limitadas à sub-rede e à bridge do Pi-hole. Elas não alteram
# o tráfego gerado pelo telefone, nem a interface tun1 usada pelo Tailscale.
adicionar_regra_iptables nat POSTROUTING -s "$subrede" -o "$interface" -j MASQUERADE
adicionar_regra_iptables "" FORWARD -i "$interface_bridge" -o "$interface" -s "$subrede" -j ACCEPT
adicionar_regra_iptables "" FORWARD -i "$interface" -o "$interface_bridge" -d "$subrede" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
echo "NAT e regras de encaminhamento exclusivos da rede Docker configurados."

echo
echo "Configuração aplicada:"
ip -4 route show table "$tabela_docker"
ip -4 rule show | awk -v prioridade="$prioridade_regra:" '$1 == prioridade'
iptables -t nat -S POSTROUTING | grep -- "-s $subrede -o $interface -j MASQUERADE" || true
echo
echo "A regra não persiste após reinicialização ou troca de rede. Execute este script novamente nesses casos."
