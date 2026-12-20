#!/bin/sh
# AX6600 swanctl/kernel-libipsec: expose charon's ipsec0 TUN to netifd and fw4.
# Do not open WAN ports here; WAN rules belong to the main-router cutover.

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

exit 0
