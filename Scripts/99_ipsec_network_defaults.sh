#!/bin/sh
# AX6600 swanctl/kernel-libipsec: expose charon's ipsec0 TUN to netifd and fw4.
# Stage disabled WAN and LAN rules. Enable them only after this device takes
# over PPPoE, as described in docs/ax6600-ipsec-postflash-commands.md.

if ! uci -q get network.ipsec_server >/dev/null; then
	uci set network.ipsec_server=interface
	uci set network.ipsec_server.device='ipsec0'
	uci set network.ipsec_server.proto='static'
	uci set network.ipsec_server.ipaddr='192.168.100.1'
	uci set network.ipsec_server.netmask='255.255.255.0'
	uci commit network
fi

if ! uci -q get firewall.ipsecserver >/dev/null; then
	uci set firewall.ipsecserver=zone
	uci set firewall.ipsecserver.name='ipsecserver'
	uci set firewall.ipsecserver.network='ipsec_server'
	uci set firewall.ipsecserver.input='REJECT'
	uci set firewall.ipsecserver.output='ACCEPT'
	uci set firewall.ipsecserver.forward='REJECT'
	uci commit firewall
fi

if ! uci -q get firewall.ipsec_dns >/dev/null; then
	uci set firewall.ipsec_dns=rule
	uci set firewall.ipsec_dns.name='Allow-IPSec-DNS'
	uci set firewall.ipsec_dns.src='ipsecserver'
	uci set firewall.ipsec_dns.proto='tcp udp'
	uci set firewall.ipsec_dns.dest_port='53'
	uci set firewall.ipsec_dns.target='ACCEPT'
	uci commit firewall
fi

if ! uci -q get firewall.ipsec_ike >/dev/null; then
	uci set firewall.ipsec_ike=rule
	uci set firewall.ipsec_ike.name='Allow-IPSec-IKE'
	uci set firewall.ipsec_ike.src='wan'
	uci set firewall.ipsec_ike.proto='udp'
	uci set firewall.ipsec_ike.dest_port='500'
	uci set firewall.ipsec_ike.target='ACCEPT'
	uci set firewall.ipsec_ike.family='ipv4'
	uci set firewall.ipsec_ike.enabled='0'
	uci commit firewall
fi

if ! uci -q get firewall.ipsec_natt >/dev/null; then
	uci set firewall.ipsec_natt=rule
	uci set firewall.ipsec_natt.name='Allow-IPSec-NAT-T'
	uci set firewall.ipsec_natt.src='wan'
	uci set firewall.ipsec_natt.proto='udp'
	uci set firewall.ipsec_natt.dest_port='4500'
	uci set firewall.ipsec_natt.target='ACCEPT'
	uci set firewall.ipsec_natt.family='ipv4'
	uci set firewall.ipsec_natt.enabled='0'
	uci commit firewall
fi

if ! uci -q get firewall.ipsec_lan_forward >/dev/null; then
	uci set firewall.ipsec_lan_forward=forwarding
	uci set firewall.ipsec_lan_forward.src='ipsecserver'
	uci set firewall.ipsec_lan_forward.dest='lan'
	uci set firewall.ipsec_lan_forward.enabled='0'
	uci commit firewall
fi

# These stock rules target LAN and do not admit IKE/ESP to the router itself.
# Keep them in UCI for inspection but disable them when they match that shape.
for name in Allow-IPSec-ESP Allow-ISAKMP; do
	section="$(uci -q show firewall | sed -n "s/^firewall\.\([^=]*\)\.name='$name'$/\1/p" | head -n 1)"
	[ -n "$section" ] || continue
	[ "$(uci -q get "firewall.$section.src")" = 'wan' ] || continue
	[ "$(uci -q get "firewall.$section.dest")" = 'lan' ] || continue
	uci set "firewall.$section.enabled=0"
	uci commit firewall
done

exit 0
