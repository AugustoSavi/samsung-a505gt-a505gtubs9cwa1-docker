#!/usr/bin/env sh
# Validate a Linux kernel .config or /proc/config.gz file without relying on
# the host's uname, sysctl, cgroup mounts, or devices.

set -u

usage() {
	cat <<'EOF'
Uso: 04-validar-config-kernel-docker.sh <config-do-kernel>

Aceita um arquivo Linux .config simples ou um config.gz comprimido. A versão
do kernel é lida do cabeçalho, portanto o script também valida uma configuração
obtida de outro computador ou dispositivo Android.
EOF
}

if [ "$#" -eq 1 ] && [ "$1" = "--help" ]; then
	usage
	exit 0
fi

if [ "$#" -ne 1 ]; then
	usage >&2
	exit 2
fi

CONFIG=$1
if [ ! -f "$CONFIG" ] || [ ! -r "$CONFIG" ]; then
	echo "error: cannot read kernel configuration: $CONFIG" >&2
	exit 2
fi

magic=$(od -An -tx1 -N2 "$CONFIG" 2>/dev/null | tr -d '[:space:]')
case "$magic" in
	1f8b)
		FORMAT=gzip
		if ! gzip -t "$CONFIG" >/dev/null 2>&1; then
			echo "error: invalid gzip kernel configuration: $CONFIG" >&2
			exit 2
		fi
		TEMP_CONFIG=$(mktemp "${TMPDIR:-/tmp}/a505gt-config-check.XXXXXX") || exit 2
		trap 'rm -f "$TEMP_CONFIG"' EXIT HUP INT TERM
		gzip -cd "$CONFIG" > "$TEMP_CONFIG"
		CONFIG_DATA=$TEMP_CONFIG
		echo "info: decompressed $CONFIG before validation"
		;;
	*)
		FORMAT=plain
		CONFIG_DATA=$CONFIG
		;;
esac

if ! grep -q '^CONFIG_' "$CONFIG_DATA"; then
	echo "error: $CONFIG is not a Linux kernel configuration" >&2
	exit 2
fi

kernel_version=$(sed -n 's/^# Linux\/[^ ]* \([^ ]*\) Kernel Configuration$/\1/p' "$CONFIG_DATA" | head -n 1)
[ -n "$kernel_version" ] || kernel_version='unknown'

EXITCODE=0
required_missing=0

if [ "${NO_COLOR:-}" = "1" ] || [ ! -t 1 ]; then
	COLOR_ENABLED=false
else
	COLOR_ENABLED=true
fi

green() {
	if [ "$COLOR_ENABLED" = true ]; then
		printf '\033[32m%s\033[0m' "$1"
	else
		printf '%s' "$1"
	fi
}

red() {
	if [ "$COLOR_ENABLED" = true ]; then
		printf '\033[31m%s\033[0m' "$1"
	else
		printf '%s' "$1"
	fi
}

check_flag() {
	name=$1
	if grep -q "^CONFIG_$name=y$" "$CONFIG_DATA"; then
		printf '%-42s ' "CONFIG_$name"
		green 'enabled'
		printf '\n'
	elif grep -q "^CONFIG_$name=m$" "$CONFIG_DATA"; then
		printf '%-42s ' "CONFIG_$name"
		green 'enabled (module)'
		printf '\n'
	else
		printf '%-42s ' "CONFIG_$name"
		red 'missing'
		printf '\n'
		EXITCODE=1
	fi
}

check_required() {
	for flag in "$@"; do
		check_flag "$flag"
	done
	if [ "$EXITCODE" -ne 0 ]; then
		required_missing=1
	fi
}

check_optional() {
	for flag in "$@"; do
		check_flag "$flag"
	done
	EXITCODE=0
}

echo "info: reading $FORMAT kernel config from $CONFIG"
echo "info: kernel version from config: $kernel_version"
echo

echo 'Required for Docker with bridge networking and overlay2:'
check_required \
	NAMESPACES NET_NS PID_NS IPC_NS UTS_NS \
	CGROUPS CGROUP_CPUACCT CGROUP_DEVICE CGROUP_FREEZER CGROUP_SCHED CPUSETS MEMCG KEYS \
	VETH BRIDGE BRIDGE_NETFILTER \
	IP_NF_FILTER IP_NF_MANGLE IP_NF_TARGET_MASQUERADE \
	IP6_NF_FILTER IP6_NF_MANGLE IP6_NF_TARGET_MASQUERADE \
	NETFILTER_XT_MATCH_ADDRTYPE NETFILTER_XT_MATCH_CONNTRACK NETFILTER_XT_MATCH_IPVS NETFILTER_XT_MARK \
	IP_NF_RAW IP_NF_NAT IP6_NF_RAW IP6_NF_NAT NF_NAT \
	POSIX_MQUEUE OVERLAY_FS

echo
echo 'Recommended / feature-dependent:'
check_optional \
	USER_NS SECCOMP SECCOMP_FILTER CGROUP_PIDS \
	BLK_CGROUP BLK_DEV_THROTTLING CGROUP_PERF CGROUP_HUGETLB \
	NET_CLS_CGROUP CGROUP_NET_PRIO CFS_BANDWIDTH FAIR_GROUP_SCHED \
	VXLAN BRIDGE_VLAN_FILTERING IPVLAN MACVLAN DUMMY \
	IP_SCTP IP_VS IP_VS_NFCT IP_VS_PROTO_TCP IP_VS_PROTO_UDP IP_VS_RR \
	NFT_CT NFT_FIB_IPV4 NFT_FIB_IPV6 NFT_FIB NFT_MASQ NFT_NAT NF_TABLES

echo
if [ "$required_missing" -eq 0 ]; then
	echo 'result: required kernel configuration is present.'
else
	echo 'result: required kernel configuration is incomplete.'
fi
echo 'note: runtime checks (mounted cgroups, forwarding sysctls and limits) are intentionally omitted.'
echo '      Run check-config.sh on the target device to validate those live settings.'

exit "$required_missing"
