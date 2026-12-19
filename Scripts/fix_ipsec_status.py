#!/usr/bin/env python3
"""Make the legacy IPsec LuCI status report this service, not any charon."""

from pathlib import Path
import sys

controller = Path(sys.argv[1])
source = controller.read_text()
old = 'luci.sys.call("/usr/bin/pgrep ipsec >/dev/null") == 0'
status = (
    'swanctl --list-conns 2>/dev/null | grep -q ^athena-server:'
    if "--swanctl" in sys.argv
    else 'command -v ipsec >/dev/null && pgrep -x starter >/dev/null && pgrep -x charon >/dev/null'
)
new = (
    'luci.sys.call("uci -q get luci-app-ipsec-server.@service[0].enabled '
    f'| grep -qx 1 && {status}") == 0'
)
if old not in source:
    raise SystemExit(f"IPsec controller status expression changed: {controller}")
controller.write_text(source.replace(old, new, 1))
