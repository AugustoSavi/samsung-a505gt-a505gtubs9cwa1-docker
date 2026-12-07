#!/data/data/com.termux/files/usr/bin/bash

# ============================================================
# Galaxy A50 - Homelab Dashboard
# ============================================================

REFRESH=3
DOCKER_SLOTS="${DOCKER_SLOTS:-6}"
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Filesystems
OS_DISK="/"
DATA_DISK="/data"

# Pi-hole
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-$SCRIPT_DIR/.env}"
PIHOLE_URL="${PIHOLE_URL:-}"
PIHOLE_PASSWORD="${PIHOLE_PASSWORD:-}"

dotenv_get() {
    local key=$1
    local env_file=$2

    sed -n "s/^${key}=//p" "$env_file" | head -n 1
}

# Variáveis exportadas têm prioridade; o restante vem de dashboard/.env.
if [[ -r "$DASHBOARD_ENV_FILE" ]]; then
    [[ -n "$PIHOLE_URL" ]] || PIHOLE_URL=$(dotenv_get PIHOLE_URL "$DASHBOARD_ENV_FILE")
    [[ -n "$PIHOLE_PASSWORD" ]] || PIHOLE_PASSWORD=$(dotenv_get PIHOLE_PASSWORD "$DASHBOARD_ENV_FILE")
fi

PIHOLE_URL="${PIHOLE_URL:-http://127.0.0.1:8081}"

# ============================================================
# Cores ANSI
# ============================================================

RESET="\033[0m"
BOLD="\033[1m"
DIM="\033[2m"

GREEN="\033[32m"
YELLOW="\033[33m"
RED="\033[31m"
CYAN="\033[36m"
BLUE="\033[34m"
MAGENTA="\033[35m"
WHITE="\033[37m"
GRAY="\033[90m"

# ============================================================
# Helpers
# ============================================================

bar() {
    local percent=${1%.*}
    local width=${2:-28}

    [[ -z "$percent" ]] && percent=0
    [[ "$percent" -lt 0 ]] && percent=0
    [[ "$percent" -gt 100 ]] && percent=100

    local filled=$((percent * width / 100))
    local empty=$((width - filled))

    local color="$GREEN"

    if (( percent >= 80 )); then
        color="$RED"
    elif (( percent >= 60 )); then
        color="$YELLOW"
    fi

    # Caracteres ASCII funcionam em Termux, SSH e fontes sem blocos Unicode.
    printf "${color}"
    printf "%${filled}s" | tr ' ' '#'

    printf "${GRAY}"
    printf "%${empty}s" | tr ' ' '-'

    printf "${RESET}"
}

human_uptime() {
    local uptime
    uptime=$(cut -d. -f1 /proc/uptime 2>/dev/null)

    [[ -z "$uptime" ]] && {
        echo "N/A"
        return
    }

    local days=$((uptime / 86400))
    local hours=$(((uptime % 86400) / 3600))
    local minutes=$(((uptime % 3600) / 60))

    if (( days > 0 )); then
        printf "%dd %02dh %02dm" "$days" "$hours" "$minutes"
    else
        printf "%02dh %02dm" "$hours" "$minutes"
    fi
}

# ============================================================
# CPU
# ============================================================

get_cpu_usage() {

    read -r _ user nice system idle iowait irq softirq steal _ < /proc/stat

    local idle1=$((idle + iowait))
    local total1=$((user + nice + system + idle + iowait + irq + softirq + steal))

    sleep 0.2

    read -r _ user nice system idle iowait irq softirq steal _ < /proc/stat

    local idle2=$((idle + iowait))
    local total2=$((user + nice + system + idle + iowait + irq + softirq + steal))

    local total_diff=$((total2 - total1))
    local idle_diff=$((idle2 - idle1))

    if (( total_diff == 0 )); then
        echo 0
        return
    fi

    echo $((100 * (total_diff - idle_diff) / total_diff))
}

# ============================================================
# RAM
# ============================================================

get_ram_usage() {

    local total
    local available

    total=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)
    available=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo)

    # Alguns kernels Android não têm MemAvailable.
    if [[ -z "$available" ]]; then

        local free buffers cached

        free=$(awk '/MemFree:/ {print $2}' /proc/meminfo)
        buffers=$(awk '/Buffers:/ {print $2}' /proc/meminfo)
        cached=$(awk '/^Cached:/ {print $2}' /proc/meminfo)

        available=$((free + buffers + cached))
    fi

    if [[ -z "$total" || "$total" -eq 0 ]]; then
        echo 0
        return
    fi

    echo $((100 * (total - available) / total))
}

# ============================================================
# Storage
# ============================================================

get_disk_usage() {
    df -P "$1" 2>/dev/null |
        awk 'NR==2 {gsub("%","",$5); print $5}'
}

get_disk_info() {
    df -hP "$1" 2>/dev/null |
        awk 'NR==2 {print $3 " / " $2}'
}

# ============================================================
# Temperature
# ============================================================

get_temperature() {

    local max=0
    local value

    for zone in /sys/class/thermal/thermal_zone*/temp; do

        [[ -r "$zone" ]] || continue

        value=$(cat "$zone" 2>/dev/null)

        [[ "$value" =~ ^[0-9]+$ ]] || continue

        # Normalmente temperatura vem em milésimos de °C
        if (( value > 1000 )); then
            value=$((value / 1000))
        fi

        # Ignora valores claramente inválidos
        if (( value > max && value < 120 )); then
            max=$value
        fi

    done

    if (( max == 0 )); then
        echo "N/A"
    else
        echo "$max"
    fi
}

# ============================================================
# Docker
# ============================================================

docker_status() {

    if ! command -v docker >/dev/null 2>&1; then
        printf " ${RED}Docker não encontrado${RESET}\n"
        return
    fi

    local containers

    containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null)

    if [[ -z "$containers" ]]; then
        printf " ${GRAY}Nenhum container encontrado${RESET}\n"
        return
    fi

    while read -r container; do

        [[ -z "$container" ]] && continue

        local state
        local health

        state=$(docker inspect \
            --format '{{.State.Status}}' \
            "$container" 2>/dev/null)

        health=$(docker inspect \
            --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
            "$container" 2>/dev/null)

        if [[ "$state" == "running" ]]; then

            if [[ "$health" == "healthy" ]]; then
                printf " ${GREEN}●${RESET} %-24s ${GREEN}RUNNING / HEALTHY${RESET}\n" "$container"

            elif [[ "$health" == "unhealthy" ]]; then
                printf " ${RED}●${RESET} %-24s ${YELLOW}RUNNING / UNHEALTHY${RESET}\n" "$container"

            elif [[ "$health" == "starting" ]]; then
                printf " ${YELLOW}●${RESET} %-24s ${YELLOW}RUNNING / STARTING${RESET}\n" "$container"

            else
                printf " ${GREEN}●${RESET} %-24s ${GREEN}RUNNING${RESET}\n" "$container"
            fi

        else
            printf " ${RED}●${RESET} %-24s ${RED}%s${RESET}\n" \
                "$container" \
                "$(echo "$state" | tr '[:lower:]' '[:upper:]')"
        fi

    done <<< "$containers"
}

# ============================================================
# Pi-hole
# ============================================================

pihole_set_v6_stats() {
    local json=$1

    echo "$json" | jq -e '.queries | type == "object"' >/dev/null 2>&1 || return 1

    PIHOLE_QUERIES=$(echo "$json" | jq -r '.queries.total // "N/A"')
    PIHOLE_BLOCKED=$(echo "$json" | jq -r '.queries.blocked // "N/A"')
    PIHOLE_PERCENT=$(echo "$json" | jq -r '.queries.percent_blocked // "N/A"')
    PIHOLE_CLIENTS=$(echo "$json" | jq -r '.clients.active // "N/A"')
    PIHOLE_DOMAINS=$(echo "$json" |
        jq -r '.gravity.domains_being_blocked // "N/A"')
}

get_pihole() {

    PIHOLE_QUERIES="N/A"
    PIHOLE_BLOCKED="N/A"
    PIHOLE_PERCENT="N/A"
    PIHOLE_CLIENTS="N/A"
    PIHOLE_DOMAINS="N/A"

    command -v curl >/dev/null 2>&1 || return
    command -v jq >/dev/null 2>&1 || return

    local json auth_json sid auth_payload
    local api_url=${PIHOLE_URL%/}

    # Pi-hole v6: sem senha, esta rota pode responder diretamente.
    json=$(curl -fsS --max-time 2 \
        -H 'Accept: application/json' \
        "${api_url}/api/stats/summary" 2>/dev/null)

    if pihole_set_v6_stats "$json"; then
        return
    fi

    # Com senha configurada, a API v6 exige uma sessão (SID).
    if [[ -n "$PIHOLE_PASSWORD" ]]; then
        auth_payload=$(jq -nc --arg password "$PIHOLE_PASSWORD" '{password: $password}')
        auth_json=$(curl -fsS --max-time 2 \
            -X POST \
            -H 'Content-Type: application/json' \
            --data "$auth_payload" \
            "${api_url}/api/auth" 2>/dev/null)
        sid=$(echo "$auth_json" | jq -r '.session.sid // empty' 2>/dev/null)

        if [[ -n "$sid" ]]; then
            json=$(curl -fsS --max-time 2 \
                -H 'Accept: application/json' \
                -H "X-FTL-SID: $sid" \
                "${api_url}/api/stats/summary" 2>/dev/null)

            # Libera a sessão criada nesta atualização.
            curl -fsS --max-time 2 \
                -X DELETE \
                -H "X-FTL-SID: $sid" \
                "${api_url}/api/auth" >/dev/null 2>&1 || true

            if pihole_set_v6_stats "$json"; then
                return
            fi
        fi
    fi

    # Fallback para instalações Pi-hole v5.

    json=$(curl -fsS --max-time 2 \
        "${api_url}/admin/api.php?summaryRaw" \
        2>/dev/null)

    if echo "$json" | jq -e 'has("dns_queries_today")' >/dev/null 2>&1; then

        PIHOLE_QUERIES=$(echo "$json" |
            jq -r '.dns_queries_today // "N/A"')

        PIHOLE_BLOCKED=$(echo "$json" |
            jq -r '.ads_blocked_today // "N/A"')

        PIHOLE_PERCENT=$(echo "$json" |
            jq -r '.ads_percentage_today // "N/A"')

        PIHOLE_CLIENTS=$(echo "$json" |
            jq -r '.unique_clients // "N/A"')

        PIHOLE_DOMAINS=$(echo "$json" |
            jq -r '.domains_being_blocked // "N/A"')

        return
    fi
}

# ============================================================
# Header
# ============================================================

header() {
    terminal_cup 0 0
    printf "${CYAN}${BOLD}╔══════════════════════════════════════════════════════════════╗${RESET}"
    terminal_cup 1 0
    printf "${CYAN}${BOLD}║                  GALAXY A50 HOMELAB                          ║${RESET}"
    terminal_cup 2 0
    printf "${CYAN}${BOLD}╚══════════════════════════════════════════════════════════════╝${RESET}"
}

# ============================================================
# Terminal dashboard
# ============================================================

terminal_cup() {
    tput cup "$1" "$2" 2>/dev/null || printf '\033[%d;%dH' "$(( $1 + 1 ))" "$(( $2 + 1 ))"
}

terminal_clear() {
    tput clear 2>/dev/null || printf '\033[2J\033[H'
}

terminal_clear_line() {
    tput el 2>/dev/null || printf '\033[K'
}

# Painel 2x2: SYSTEM | DOCKER na parte superior; PI-HOLE | vazio abaixo.
TERMINAL_COLS=$(tput cols 2>/dev/null || echo 80)
[[ "$TERMINAL_COLS" =~ ^[0-9]+$ ]] || TERMINAL_COLS=80
(( TERMINAL_COLS < 64 )) && TERMINAL_COLS=64

RIGHT_COL=$((TERMINAL_COLS / 2 + 1))
PANEL_WIDTH=$((RIGHT_COL - 2))
BAR_WIDTH=$((PANEL_WIDTH - 19))
(( BAR_WIDTH < 10 )) && BAR_WIDTH=10
(( BAR_WIDTH > 16 )) && BAR_WIDTH=16

SYSTEM_TITLE_ROW=4
PANEL_DIVIDER_ROW=5
CPU_ROW=7
RAM_ROW=8
OS_DISK_ROW=10
DATA_DISK_ROW=11
TEMP_ROW=13
UPTIME_ROW=14
DOCKER_FIRST_ROW=7
MATRIX_DIVIDER_ROW=15
PIHOLE_TITLE_ROW=16
PIHOLE_DIVIDER_ROW=17
PIHOLE_QUERIES_ROW=18
PIHOLE_BLOCKED_ROW=19
PIHOLE_PERCENT_ROW=20
PIHOLE_CLIENTS_ROW=21
PIHOLE_DOMAINS_ROW=22
FOOTER_ROW=23

if ! [[ "$DOCKER_SLOTS" =~ ^[1-9][0-9]*$ ]]; then
    DOCKER_SLOTS=6
fi

(( DOCKER_SLOTS > 6 )) && DOCKER_SLOTS=6

panel_divider() {
    local width=$1
    printf ' '
    printf "%$((width - 1))s" '' | tr ' ' '-'
}

draw_matrix_borders() {
    local row

    for ((row = SYSTEM_TITLE_ROW; row < MATRIX_DIVIDER_ROW; row++)); do
        terminal_cup "$row" $((RIGHT_COL - 2))
        printf "${GRAY}|${RESET}"
    done

    for ((row = PIHOLE_TITLE_ROW; row < FOOTER_ROW; row++)); do
        terminal_cup "$row" $((RIGHT_COL - 2))
        printf "${GRAY}|${RESET}"
    done
}

draw_static_layout() {
    terminal_clear
    header

    terminal_cup "$SYSTEM_TITLE_ROW" 0
    printf "${BLUE}${BOLD} SYSTEM${RESET}"
    terminal_cup "$PANEL_DIVIDER_ROW" 0
    printf "${GRAY}"
    panel_divider "$PANEL_WIDTH"
    printf "${RESET}"

    terminal_cup "$SYSTEM_TITLE_ROW" "$RIGHT_COL"
    printf "${BLUE}${BOLD} DOCKER CONTAINERS${RESET}"
    terminal_cup "$PANEL_DIVIDER_ROW" "$RIGHT_COL"
    printf "${GRAY}"
    panel_divider "$PANEL_WIDTH"
    printf "${RESET}"

    terminal_cup "$PIHOLE_TITLE_ROW" 0
    printf "${BLUE}${BOLD} PI-HOLE${RESET}"
    terminal_cup "$PIHOLE_DIVIDER_ROW" 0
    printf "${GRAY}"
    panel_divider "$PANEL_WIDTH"
    printf "${RESET}"

    terminal_cup "$MATRIX_DIVIDER_ROW" 0
    printf "${GRAY}"
    panel_divider "$PANEL_WIDTH"
    printf "${RESET}"
    terminal_cup "$MATRIX_DIVIDER_ROW" $((RIGHT_COL - 2))
    printf "${GRAY}+${RESET}"
    terminal_cup "$MATRIX_DIVIDER_ROW" "$RIGHT_COL"
    printf "${GRAY}"
    panel_divider "$PANEL_WIDTH"
    printf "${RESET}"

    draw_matrix_borders
}

draw_system_values() {
    terminal_cup "$CPU_ROW" 0
    printf " CPU Usage    "
    bar "$CPU" "$BAR_WIDTH"
    printf "  ${BOLD}%3s%%${RESET}" "$CPU"
    terminal_clear_line

    terminal_cup "$RAM_ROW" 0
    printf " RAM Usage    "
    bar "$RAM" "$BAR_WIDTH"
    printf "  ${BOLD}%3s%%${RESET}" "$RAM"
    terminal_clear_line

    terminal_cup "$OS_DISK_ROW" 0
    printf " OS Storage   "
    bar "${OS_USAGE:-0}" "$BAR_WIDTH"
    printf "  ${BOLD}%3s%%${RESET}" "${OS_USAGE:-0}"
    terminal_clear_line

    terminal_cup "$DATA_DISK_ROW" 0
    printf " Data Disk    "
    bar "${DATA_USAGE:-0}" "$BAR_WIDTH"
    printf "  ${BOLD}%3s%%${RESET}" "${DATA_USAGE:-0}"
    terminal_clear_line

    terminal_cup "$TEMP_ROW" 0
    printf " Temperature  ${MAGENTA}${BOLD}%s°C${RESET}" "$TEMP"
    terminal_clear_line

    terminal_cup "$UPTIME_ROW" 0
    printf " Uptime       ${CYAN}${BOLD}%s${RESET}" "$UPTIME"
    terminal_clear_line
}

docker_compact_status() {
    local containers container state health status color
    local name_width=$((PANEL_WIDTH - 13))

    (( name_width < 10 )) && name_width=10

    if ! command -v docker >/dev/null 2>&1; then
        printf " ${RED}Docker não encontrado${RESET}\n"
        return
    fi

    containers=$(docker ps -a --format '{{.Names}}' 2>/dev/null)
    if [[ -z "$containers" ]]; then
        printf " ${GRAY}Nenhum container${RESET}\n"
        return
    fi

    while read -r container; do
        [[ -z "$container" ]] && continue

        state=$(docker inspect --format '{{.State.Status}}' "$container" 2>/dev/null)
        health=$(docker inspect \
            --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' \
            "$container" 2>/dev/null)

        color="$GREEN"
        status="RUNNING"

        if [[ "$state" != "running" ]]; then
            color="$RED"
            status=$(echo "$state" | tr '[:lower:]' '[:upper:]')
        elif [[ "$health" == "healthy" ]]; then
            status="HEALTHY"
        elif [[ "$health" == "unhealthy" ]]; then
            color="$RED"
            status="UNHEALTHY"
        elif [[ "$health" == "starting" ]]; then
            color="$YELLOW"
            status="STARTING"
        fi

        printf " ${color}●${RESET} %-${name_width}.${name_width}s ${color}%s${RESET}\n" \
            "$container" "$status"
    done <<< "$containers"
}

draw_docker_values() {
    local -a lines
    local index row total

    mapfile -t lines < <(docker_compact_status)
    total=${#lines[@]}

    for ((index = 0; index < DOCKER_SLOTS; index++)); do
        row=$((DOCKER_FIRST_ROW + index))
        terminal_cup "$row" "$RIGHT_COL"

        if (( total > DOCKER_SLOTS && index == DOCKER_SLOTS - 1 )); then
            printf " ${GRAY}... e mais %d container(s)${RESET}" "$((total - DOCKER_SLOTS + 1))"
        elif (( index < total )); then
            printf '%s' "${lines[index]}"
        fi

        terminal_clear_line
    done
}

draw_pihole_values() {
    terminal_cup "$PIHOLE_QUERIES_ROW" 0
    printf " ${CYAN}Queries${RESET}          %s" "$PIHOLE_QUERIES"
    terminal_clear_line

    terminal_cup "$PIHOLE_BLOCKED_ROW" 0
    printf " ${CYAN}Blocked${RESET}          %s" "$PIHOLE_BLOCKED"
    terminal_clear_line

    terminal_cup "$PIHOLE_PERCENT_ROW" 0
    printf " ${CYAN}Blocked %%${RESET}        %s%%" "$PIHOLE_PERCENT"
    terminal_clear_line

    terminal_cup "$PIHOLE_CLIENTS_ROW" 0
    printf " ${CYAN}Active Clients${RESET}   %s" "$PIHOLE_CLIENTS"
    terminal_clear_line

    terminal_cup "$PIHOLE_DOMAINS_ROW" 0
    printf " ${CYAN}Blocked Domains${RESET}  %s" "$PIHOLE_DOMAINS"
    terminal_clear_line
}

draw_footer() {
    terminal_cup "$FOOTER_ROW" 0
    printf "${GRAY} Updated: %s | Refresh: %ss | Ctrl+C to exit${RESET}" \
        "$(date '+%d/%m/%Y %H:%M:%S')" "$REFRESH"
    terminal_clear_line

    draw_matrix_borders
}

restore_cursor() {
    tput cnorm 2>/dev/null || true
    terminal_cup $((FOOTER_ROW + 1)) 0
    printf '\n'
}

stop_dashboard() {
    trap - EXIT
    restore_cursor
    exit 0
}

tput civis 2>/dev/null || true
trap restore_cursor EXIT
trap stop_dashboard INT TERM
draw_static_layout

while true; do

    CPU=$(get_cpu_usage)
    RAM=$(get_ram_usage)

    OS_USAGE=$(get_disk_usage "$OS_DISK")
    DATA_USAGE=$(get_disk_usage "$DATA_DISK")

    OS_INFO=$(get_disk_info "$OS_DISK")
    DATA_INFO=$(get_disk_info "$DATA_DISK")

    TEMP=$(get_temperature)
    UPTIME=$(human_uptime)

    get_pihole

    draw_system_values
    draw_docker_values
    draw_pihole_values
    draw_footer

    sleep "$REFRESH"

done
