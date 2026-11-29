#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Copyright (C) 2025 MediaTek Inc.
# Copyright (C) 2026 nanchuci <nanchuci023@gmail.com>
#
# Configuration flags

CONFIG_FW=/etc/config/firewall

show_help() {
	echo "Usage: $(basename $0) [-h] [-f] [-m hw|sw] [-t nftables|iptables]"
	echo ""
	echo "Options:"
	echo "  -h, --help           Display this help message"
	echo "  -f, --flush          Disable all flow offload"
	echo "  -m, --mode [hw|sw]   Offload mode: hw (default) or sw"
	echo "  -t, --tool [nftables|iptables]  Kept for compatibility; only nftables works on 25.12"
	echo ""
	echo "Notes:"
	echo "  On MediaTek PPE platforms HNAT is already the hardware fast path."
	echo "  Enabling fw4 flow offload would hijack HNAT, so this script keeps it"
	echo "  off and tells you why instead of silently doing nothing useful."
}

hwrite_cfg() {
	# $1: option, $2: value
	if [ -f "$CONFIG_FW" ] && uci -q get "firewall.@defaults[0]" >/dev/null 2>&1; then
		uci -q set "firewall.@defaults[0].$1=$2"
	else
		uci -q set "firewall.$1=$2"
	fi
}

fw4_reload() {
	if [ -x /etc/init.d/firewall ]; then
		/etc/init.d/firewall reload >/dev/null 2>&1
	else
		fw4 reload >/dev/null 2>&1
	fi
}

hnat_active() {
	# 有 debugfs 且 hook 开着，或模块已经加载
	if [ -r /sys/kernel/debug/hnat/hook_toggle ]; then
		[ "$(cat /sys/kernel/debug/hnat/hook_toggle 2>/dev/null)" = "enabled" ] && return 0
	fi
	lsmod 2>/dev/null | grep -q -E "mtkhnat|mtk_ppe" && return 0
	return 1
}

offload_disable() {
	hwrite_cfg flow_offloading 0
	hwrite_cfg flow_offloading_hw 0
	uci -q commit firewall
	fw4_reload
	echo "flow offload disabled (fw4 flow_offloading=0, flow_offloading_hw=0)"
}

offload_enable() {
	local mode="$1"

	if hnat_active; then
		echo "HNAT is active: forcing fw4 flow offload OFF."
		echo "  HNAT hooks PRE_ROUTING/POST_ROUTING (hnat_nf_hook.c:5041); fw4 flowtable"
		echo "  hooks ingress, which runs earlier, so it would hijack every offloadable"
		echo "  flow and leave the PPE table empty. Use one fast path, not two."
		offload_disable
		return 0
	fi

	hwrite_cfg flow_offloading 1
	if [ "$mode" = "1" ]; then
		hwrite_cfg flow_offloading_hw 1
	else
		hwrite_cfg flow_offloading_hw 0
	fi
	uci -q commit firewall

	if ! fw4_reload; then
		echo "Error: fw4 reload failed" >&2
		return 1
	fi

	if [ "$mode" = "1" ]; then
		echo "flow offload enabled: fw4 flow_offloading=1, flow_offloading_hw=1 (hardware)"
	else
		echo "flow offload enabled: fw4 flow_offloading=1, flow_offloading_hw=0 (software)"
	fi
}

main() {
	local HW_OFFLOAD=1

	while [ $# -gt 0 ]; do
		case "$1" in
			-h|--help)
				show_help
				return 0
				;;
			-f|--flush)
				offload_disable
				return 0
				;;
			-m|--mode)
				case "${2:-}" in
					hw) HW_OFFLOAD=1 ;;
					sw) HW_OFFLOAD=0 ;;
					*)
						echo "Error: --mode requires hw|sw" >&2
						show_help
						return 1
						;;
				esac
				shift 2
				;;
			-t|--tool)
				case "${2:-}" in
					nftables|nft)
						;;
					iptables|ipt)
						echo "Error: iptables is not available on OpenWrt 25.12 (nftables only)." >&2
						echo "       fw4 flow offload is enabled through /etc/config/firewall instead." >&2
						return 1
						;;
					*)
						echo "Error: --tool requires nftables|iptables" >&2
						show_help
						return 1
						;;
				esac
				shift 2
				;;
			*)
				echo "Error: Unknown option '$1'" >&2
				show_help
				return 1
				;;
		esac
	done

	offload_enable "$HW_OFFLOAD"
}

case "$0" in
	*flowtable.sh)
		main "$@"
		;;
esac
