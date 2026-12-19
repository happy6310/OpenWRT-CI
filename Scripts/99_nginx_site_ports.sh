#!/bin/sh
# On first boot, reserve port 80 for LuCI (uhttpd) and 8080 for Nginx's
# bundled default site. Nginx Manager sites may use other LAN ports.
set -eu

if uci -q get nginx._lan >/dev/null 2>&1; then
    uci -q delete nginx._lan.listen || true
    uci add_list nginx._lan.listen='8080 default_server'
    uci add_list nginx._lan.listen='[::]:8080 default_server'
    uci -q delete nginx._redirect2ssl || true
    uci commit nginx
fi

/etc/init.d/nginx restart >/dev/null 2>&1 || logger -t nginx-site-ports 'Nginx did not start; inspect nginx -t'
exit 0
