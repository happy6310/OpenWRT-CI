#!/usr/bin/env python3
"""Discover missing DHCP names from mDNS; preview by default.

Run on the router. Applying creates name-only UCI host entries, so DHCP keeps
assigning addresses dynamically. It never guesses from MAC vendor or logs.
"""

import argparse
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path


GENERIC = {"iphone", "ipad", "android", "mac", "localhost", "unknown"}
MAC_RE = re.compile(r"(?i)[0-9a-f]{2}(?::[0-9a-f]{2}){5}")
NAME_RE = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\Z")


def command(*args, timeout=10):
    return subprocess.run(args, text=True, capture_output=True, timeout=timeout)


def existing_hosts():
    result = command("uci", "-q", "show", "dhcp")
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or "cannot read UCI dhcp")
    types = {}
    fields = {}
    for line in result.stdout.splitlines():
        key, _, value = line.partition("=")
        if not key.startswith("dhcp."):
            continue
        rest = key[5:]
        if "." not in rest:
            types[rest] = value.strip("'")
        else:
            section, field = rest.rsplit(".", 1)
            fields.setdefault(section, {})[field] = value
    macs, names = set(), set()
    for section, data in fields.items():
        if types.get(section) != "host":
            continue
        macs.update(mac.lower() for mac in MAC_RE.findall(data.get("mac", "")))
        if data.get("name"):
            names.add(data["name"].strip("'").lower())
    return macs, names


def discover(ip, timeout):
    try:
        result = command("avahi-resolve-address", "-4", ip, timeout=timeout)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None
    if result.returncode:
        return None
    parts = result.stdout.strip().split()
    if len(parts) != 2 or parts[0] != ip or not parts[1].lower().endswith(".local"):
        return None
    name = parts[1][:-6].lower()
    if name in GENERIC or not NAME_RE.fullmatch(name):
        return None
    return name


def leases(path, selected_ip):
    now = time.time()
    for line in path.read_text().splitlines():
        parts = line.split()
        if len(parts) < 5:
            continue
        expiry, mac, ip, hostname = parts[:4]
        if hostname != "*" or (selected_ip and ip != selected_ip):
            continue
        if not MAC_RE.fullmatch(mac):
            continue
        try:
            if int(expiry) != 0 and int(expiry) <= now:
                continue
        except ValueError:
            continue
        yield ip, mac.lower()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lease-file", type=Path, default=Path("/tmp/dhcp.leases"))
    parser.add_argument("--ip", help="inspect only one lease address")
    parser.add_argument("--timeout", type=int, default=4)
    parser.add_argument("--apply", action="store_true", help="save name-only UCI host entries")
    args = parser.parse_args()

    if not shutil.which("avahi-resolve-address"):
        raise RuntimeError("avahi-resolve-address is missing (install avahi-utils)")

    existing_macs, used_names = existing_hosts()
    for line in args.lease_file.read_text().splitlines():
        parts = line.split()
        if len(parts) >= 4 and parts[3] != "*":
            used_names.add(parts[3].lower())

    found = []
    for ip, mac in leases(args.lease_file, args.ip):
        if mac in existing_macs:
            print(f"SKIP {ip}: MAC already configured")
            continue
        name = discover(ip, args.timeout)
        if not name:
            print(f"SKIP {ip}: no unique ASCII mDNS name available")
            continue
        if name in used_names:
            print(f"SKIP {ip}: name {name} is already in use")
            continue
        used_names.add(name)
        found.append((ip, mac, name))
        print(f"FOUND {ip} {mac} -> {name}")

    if not args.apply:
        print(f"PREVIEW: {len(found)} mapping(s); DHCP configuration unchanged")
        return
    if not found:
        print("No changes")
        return
    pending = command("uci", "-q", "changes", "dhcp")
    if pending.returncode or pending.stdout.strip():
        raise RuntimeError("DHCP has pending UCI changes; refusing to overwrite them")
    for _, mac, name in found:
        section = command("uci", "add", "dhcp", "host")
        if section.returncode:
            raise RuntimeError(section.stderr.strip() or "uci add failed")
        section_id = section.stdout.strip()
        for field, value in (("mac", mac), ("name", name)):
            result = command("uci", "set", f"dhcp.{section_id}.{field}={value}")
            if result.returncode:
                raise RuntimeError(result.stderr.strip() or f"uci set {field} failed")
    result = command("uci", "commit", "dhcp")
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or "uci commit failed")
    result = command("/etc/init.d/dnsmasq", "reload", timeout=30)
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or "dnsmasq reload failed")
    print(f"APPLIED: {len(found)} name-only host entry/entries; reconnect clients to refresh leases")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
