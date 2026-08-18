#!/usr/bin/env bash

# Verifica as portas publicadas pelo compose do Pi-hole antes de iniciá-lo.
# Execute com sudo para que o ss consiga mostrar processos de outros usuários.

set -uo pipefail

if ! command -v ss >/dev/null 2>&1; then
  echo "Erro: o comando 'ss' não foi encontrado. Instale o pacote iproute2."
  exit 2
fi

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Aviso: execute com sudo para identificar processos de outros usuários."
  echo
fi

conflitos=0
falhas=0

verificar_porta() {
  local porta="$1"
  local protocolo="$2"
  local descricao="$3"
  local resultado
  local codigo_saida
  local detalhes_de_processo=1
  local -a argumentos argumentos_sem_processo

  if [[ "$protocolo" == "TCP" ]]; then
    argumentos=(-H -lntp)
    argumentos_sem_processo=(-H -lnt)
  else
    argumentos=(-H -lnup)
    argumentos_sem_processo=(-H -lnu)
  fi

  resultado="$(ss "${argumentos[@]}" "sport = :${porta}" 2>&1)"
  codigo_saida=$?

  # Alguns ambientes só permitem listar sockets sem a opção -p. Nesse caso,
  # ainda é possível descobrir se existe conflito, mas não o processo dono.
  if [[ "$codigo_saida" -ne 0 || "$resultado" == *"Cannot open netlink socket"* ]]; then
    detalhes_de_processo=0
    resultado="$(ss "${argumentos_sem_processo[@]}" "sport = :${porta}" 2>&1)"
    codigo_saida=$?
  fi

  printf '%s (%s/%s): ' "$descricao" "$porta" "$protocolo"
  if [[ "$codigo_saida" -ne 0 || "$resultado" == *"Cannot open netlink socket"* ]]; then
    echo "não foi possível verificar"
    echo "$resultado" | sed 's/^/  /'
    falhas=1
    return
  fi

  if [[ -z "$resultado" ]]; then
    echo "livre"
    return
  fi

  echo "EM USO"
  echo "$resultado" | sed 's/^/  /'
  if [[ "$detalhes_de_processo" -eq 0 ]]; then
    echo "  Processo não disponível sem privilégios; execute com sudo para tentar identificá-lo."
  fi
  conflitos=1

  if command -v docker >/dev/null 2>&1; then
    local containers
    containers="$(docker ps --format '{{.Names}}\t{{.Ports}}' 2>/dev/null | awk -v porta=":${porta}->" 'index($0, porta) { print }')"
    if [[ -n "$containers" ]]; then
      echo "  Contêiner(es) Docker que publicam esta porta:"
      echo "$containers" | sed 's/^/    /'
    fi
  fi
}

echo "Verificando portas necessárias para o Pi-hole..."
echo
verificar_porta 53 TCP "DNS"
verificar_porta 53 UDP "DNS"
verificar_porta 8081 TCP "Painel web"
echo

if [[ "$falhas" -ne 0 ]]; then
  echo "Não foi possível verificar todas as portas. Execute o script com sudo ou corrija o acesso ao comando ss."
  exit 2
fi

if [[ "$conflitos" -eq 0 ]]; then
  echo "Nenhum conflito encontrado. É seguro executar: docker compose up -d"
  exit 0
fi

echo "Há porta(s) em uso. Libere ou reconfigure o serviço indicado antes de subir o Pi-hole."
exit 1
