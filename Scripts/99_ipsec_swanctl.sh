#!/bin/sh /etc/rc.common
# AX6600: manage the existing strongSwan 6 swanctl daemon from the LuCI switch.
START=99
STOP=15

CONFIG=luci-app-ipsec-server
CONF=/etc/swanctl/athena-ipsec-server.conf
EMPTY=/tmp/athena-ipsec-empty.conf

unload_server() {
	# Do not unload another swanctl service's connections.
	if swanctl --list-conns 2>/dev/null | grep -E '^([^ :]+):' | grep -qv '^athena-server:'; then
		logger -t ipsec-server 'Other swanctl connections loaded; refusing global reload'
		return 1
	fi
	printf 'connections {}\npools {}\nsecrets {}\n' > "$EMPTY"
	swanctl --load-all --clear --file "$EMPTY" >/tmp/ipsec-server-start.log 2>&1
	local result=$?
	rm -f "$EMPTY"
	return "$result"
}

start() {
	[ "$(uci -q get "$CONFIG.@service[0].enabled")" = 1 ] || return 0
	[ "$(uci -q get "$CONFIG.@service[0].l2tp_enable")" != 1 ] || {
		logger -t ipsec-server 'L2TP is not supported by the AX6600 swanctl backend'
		return 1
	}
	command -v swanctl >/dev/null 2>&1 || return 1
	if swanctl --list-conns 2>/dev/null | grep -E '^([^ :]+):' | grep -qv '^athena-server:'; then
		logger -t ipsec-server 'Other swanctl connections loaded; refusing global reload'
		return 1
	fi
	local clientip secret secret64 section username password password64 users count
	clientip=$(uci -q get "$CONFIG.@service[0].clientip")
	secret=$(uci -q get "$CONFIG.@service[0].secret")
	[ -n "$clientip" ] && [ -n "$secret" ] || return 1
	secret64=$(printf %s "$secret" | openssl base64 -A) || return 1
	[ -n "$secret64" ] || return 1
	cat > "$CONF" <<-EOF
	connections {
	 athena-server {
	  version = 1
	  local_addrs = %any
	  proposals = aes128-sha1-modp2048
	  pools = athena-pool
	  local { auth = psk }
	  remote { auth = psk }
	  remote-xauth { auth = xauth }
	  children {
	   athena-net {
	    local_ts = 0.0.0.0/0
	    esp_proposals = aes128-sha1
	   }
	  }
	 }
	}
	pools {
	 athena-pool { addrs = $clientip }
	}
	secrets {
	 ike-athena { secret = 0s$secret64 }
	EOF
	count=0
	users="$(uci -q show "$CONFIG" | sed -n "s/^${CONFIG}\.\([^=]*\)=ipsec_users$/\1/p")"
	for section in $users; do
		[ "$(uci -q get "$CONFIG.$section.enabled")" = 1 ] || continue
		username="$(uci -q get "$CONFIG.$section.username")"
		password="$(uci -q get "$CONFIG.$section.password")"
		case "$username" in
			''|*[!a-zA-Z0-9_.@-]*)
				logger -t ipsec-server 'Invalid XAuth username in UCI'
				return 1
				;;
		esac
		[ -n "$password" ] || {
			logger -t ipsec-server 'Enabled XAuth user has no password'
			return 1
		}
		password64="$(printf %s "$password" | openssl base64 -A)" || return 1
		count=$((count + 1))
		printf ' xauth-%s {\n  id = %s\n  secret = 0s%s\n }\n' "$count" "$username" "$password64" >> "$CONF"
	done
	[ "$count" -gt 0 ] || {
		logger -t ipsec-server 'No enabled XAuth users configured'
		return 1
	}
	printf '}\n' >> "$CONF"
	chmod 600 "$CONF"
	swanctl --load-all --file "$CONF" >/tmp/ipsec-server-start.log 2>&1 || return 1
	if grep -q 'loading shared secret failed' /tmp/ipsec-server-start.log; then
		return 1
	fi
	swanctl --list-conns | grep -q '^athena-server:'
}

stop() {
	unload_server
}

reload() {
	unload_server || return 1
	start
}
