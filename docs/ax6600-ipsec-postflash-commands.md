# AX6600 刷入新版固件后：逐条执行的 IPsec、DNS、DHCP 命令

**与 [AX6000 → AX6600 主迁移文档](ax6000-to-ax6600-main-router.md)一起使用。**主迁移文档决定何时拔线、拨号和回退；本页提供其中 IPsec、DNS、DHCP 的具体命令。主文档第 5.3 节执行本页第 1–3 步；主文档第 6 节完成拨号后，按第 7 节顺序执行本页第 4–6 步。不要在双层路由阶段提前执行第 4 步。

适用：仓库包含 `Scripts/99_ipsec_network_defaults.sh` 和新版 `Scripts/99_ipsec_swanctl.sh` 的 **AX6600 新构建固件**。在电脑终端连接到雅典娜主网后执行。命令针对当前规划：AX6600 LAN `192.168.10.1/24`，IPsec 客户端池 `192.168.100.10/24`，VPN 网关 `192.168.100.1`。**不要把 AX6000 整份 `/etc/config/network`、`firewall` 或 `dhcp` 覆盖到 AX6600。**

`ipsec0` 由运行中的 strongSwan `charon` 创建，不是刷入镜像后就永久存在的一块物理网卡。固件已预置名为 `ipsec_server` 的 LuCI 接口配置和匹配的防火墙区域；如果 `charon` 尚未启动，`ip -d link show ipsec0` 暂时查不到。新版 `/usr/sbin/ax6600-ipsec-setup` 可以重复执行，补齐缺项而保留已经存在的同名配置。防火墙的 WAN UDP 500/4500 和 VPN→LAN 规则预置为**关闭**，在第 4 步由你切主路由后打开。

## 1. SSH 登录，备份配置

在电脑终端运行：

```sh
ssh root@192.168.10.1
```

接下来都在 AX6600 的 SSH 终端运行。先检查新版脚本存在，并备份当前配置：

```sh
command -v ax6600-ipsec-setup
cp -a /etc/config/network /root/network.before-ipsec
cp -a /etc/config/firewall /root/firewall.before-ipsec
cp -a /etc/config/dhcp /root/dhcp.before-ipsec
```

第一条应输出 `/usr/sbin/ax6600-ipsec-setup`。如果没有输出，当前固件不是包含本修复的新构建版：先停止，不照搬后续命令；当前已热部署的雅典娜除外，它也已安装此命令。

## 2. 补齐 `ipsec0` 对应网络和防火墙基础配置

```sh
ax6600-ipsec-setup
ifup ipsec_server
fw4 check
fw4 reload
```

`ipsec0` 由已经运行的 `charon` 创建；若尚不存在，先执行第 3 步加载 IPsec 服务，再重新运行 `ifup ipsec_server`。接着逐条检查：

```sh
uci show network.ipsec_server
ip -4 addr show dev ipsec0
ubus call network.interface.ipsec_server status | grep '"up"'
uci show firewall.ipsecserver
uci show firewall.ipsec_dns
uci show firewall.ipsec_ike
uci show firewall.ipsec_natt
uci show firewall.ipsec_lan_forward
```

预期：接口绑定 `ipsec0`、地址为 `192.168.100.1/24`、`"up": true`；区域 `ipsecserver` 绑定该接口且入站/转发为 `REJECT`，DNS TCP/UDP 53 规则存在。`ipsec_ike`、`ipsec_natt`、`ipsec_lan_forward` 此时均为 `enabled='0'`。若 `ipsec0` 不存在，先完成第 3 步，再重新执行 `ifup ipsec_server` 和上述检查。

## 3. 配置 IPsec 服务与用户，然后检查 XAuth

如果刷机保留了 AX6600 的配置，先检查用户与密钥是否已存在，**命令不显示密码**：

```sh
uci -q get 'luci-app-ipsec-server.ipsec.clientip'
uci -q get 'luci-app-ipsec-server.ipsec.secret' >/dev/null && echo 'PSK 已配置'
uci -q get 'luci-app-ipsec-server.@ipsec_users[0].username'
uci -q get 'luci-app-ipsec-server.@ipsec_users[0].password' >/dev/null && echo 'XAuth 密码已配置'
```

若缺密钥或用户，使用下面的交互命令输入。密码仅在终端提示时输入，不写在文档或命令历史里。若终端意外保持无回显，运行 `stty echo` 恢复。

```sh
uci -q get 'luci-app-ipsec-server.ipsec' >/dev/null || uci set 'luci-app-ipsec-server.ipsec=service'
uci -q get 'luci-app-ipsec-server.@ipsec_users[0]' >/dev/null || uci add luci-app-ipsec-server ipsec_users
uci set 'luci-app-ipsec-server.ipsec.clientip=192.168.100.10/24'
uci set 'luci-app-ipsec-server.ipsec.l2tp_enable=0'
printf 'IPsec 预共享密钥: '; stty -echo; IFS= read -r IPSEC_PSK; stty echo; printf '\n'
printf 'XAuth 用户名: '; IFS= read -r IPSEC_USER
printf 'XAuth 密码: '; stty -echo; IFS= read -r IPSEC_PASS; stty echo; printf '\n'
uci set "luci-app-ipsec-server.ipsec.secret=$IPSEC_PSK"
uci set "luci-app-ipsec-server.@ipsec_users[0].username=$IPSEC_USER"
uci set "luci-app-ipsec-server.@ipsec_users[0].password=$IPSEC_PASS"
uci set 'luci-app-ipsec-server.@ipsec_users[0].enabled=1'
uci set 'luci-app-ipsec-server.ipsec.enabled=1'
uci commit luci-app-ipsec-server
unset IPSEC_PSK IPSEC_USER IPSEC_PASS
/etc/init.d/luci-app-ipsec-server enable
/etc/init.d/luci-app-ipsec-server reload
```

如已有密钥和用户，**不要重输密钥**；只需确认 IPsec 页面“启用”打开，并执行最后两条服务命令。验证：

```sh
swanctl --list-conns | grep '^athena-server:'
grep -E "loaded (ike|xauth) secret|loaded pool|loaded connection|failed" /tmp/ipsec-server-start.log
ip -4 addr show dev ipsec0
```

预期包含 `athena-server`、`loaded ike secret`、至少一条 `loaded xauth secret`，以及 `192.168.100.1/24`。目前在运行中的 AX6600 上已验证这些项目。**这仍不等于手机已从外网拨通**。

## 4. AX6600 接管 PPPoE 后才开放 IPsec WAN 端口

先按[主路由切换文档](ax6000-to-ax6600-main-router.md)完成拨号，并确认下面第一条输出 `pppoe`，第二条包含 `"up": true`。如果 WAN 仍是红米分配的 `192.168.31.x`，先不要执行下面的 `uci set`：

```sh
uci get network.wan.proto
ubus call network.interface.wan status | grep '"up"'
```

确认 AX6600 已直接拨号后，启用固件预置的 IKE、NAT-T 与 VPN→LAN 转发：

```sh
uci set 'firewall.ipsec_ike.enabled=1'
uci set 'firewall.ipsec_natt.enabled=1'
uci set 'firewall.ipsec_lan_forward.enabled=1'
uci commit firewall
fw4 check && fw4 reload
```

核对结果：

```sh
uci get firewall.ipsec_ike.enabled
uci get firewall.ipsec_natt.enabled
uci get firewall.ipsec_lan_forward.enabled
fw4 print 2>/dev/null | grep -E 'Allow-IPSec-IKE|Allow-IPSec-NAT-T|ipsecserver'
```

前三条应输出 `1`。当前客户端走 NAT-T 时重点是 UDP 500/4500；旧固件还留有两条错误地指向 `lan` 的 `Allow-ISAKMP`/`Allow-IPSec-ESP`，新版预置脚本会将它们禁用。只有蜂窝网络实测表明还需要裸 ESP 时，再单独增加 WAN→路由器 ESP 规则。若以后只允许 VPN 到特定 NAS/端口，可把 `ipsec_lan_forward` 重新设为 `0`，改用精确通信规则。

手机**关闭家中 Wi-Fi，使用蜂窝网络**连接 IPsec。确认手机得到 `192.168.100.x`，能解析所需域名，能访问允许的 `192.168.10.x` 服务。没有实测成功前，不要把“界面运行中”视为 VPN 已可用。

## 5. DNS 记录和 DHCP：切换后再搬具体设备

当前 AX6600 的 dnsmasq 域为 `lan`，OpenClash 启用时上游为 `127.0.0.1#7874`。切换后先执行：

```sh
uci get dhcp.@dnsmasq[0].domain
uci get dhcp.@dnsmasq[0].server
netstat -lnptu | grep ':7874'
nslookup openwrt.org 192.168.10.1
```

预期 `domain=lan`，OpenClash 运行时 7874 有监听，域名有应答。不要在停掉 OpenClash 后仍把 dnsmasq 指向无人监听的 7874；如果返回 `198.18.x.x`，这是 OpenClash 对外网域名的 Fake-IP，应以本地域名实际地址另行验证。

旧 AX6000 有 3 条 DNS 记录。以下命令只先迁移确定的新路由短名称 `h`，其它两条要等 NAS 新地址和外部目标 IP 核对后，再按仓库外的本地私有参数表逐条填写：

```sh
uci set 'dhcp.router_alias=domain'
uci set 'dhcp.router_alias.name=h'
uci set 'dhcp.router_alias.ip=192.168.10.1'
uci commit dhcp
/etc/init.d/dnsmasq reload
nslookup h 192.168.10.1
```

AX6600 DHCP 地址池目前与 AX6000 一样：起始 `100`、数量 `150`、租期 `12h`；切换后发放 `192.168.10.100–249`。可直接检查，无需重复设置：

```sh
uci show dhcp.lan | grep -E 'start|limit|leasetime'
```

AX6000 的两条手机/平板名称记录**没有固定 IP**。若需迁入，先从 AX6000 的 LuCI 核对各自 MAC，再在 AX6600 为每台设备执行以下模板（将 `设备MAC`、`设备英文名` 替换成核对过的值）：

```sh
uci add dhcp host
uci set 'dhcp.@host[-1].mac=设备MAC'
uci set 'dhcp.@host[-1].name=设备英文名'
uci commit dhcp
/etc/init.d/dnsmasq reload
```

不要求固定 IP 时，IP 字段留空。NAS 若要固定为 `192.168.10.20`，先确认该地址未被占用且 NAS 已迁入新网段，再给它建静态租约并更新 NAS 域名记录。最后在 **状态 → 概览 → 活动 DHCP 租约** 检查地址和名称；AX6000 改 AP 后关闭它的 DHCP、DHCPv6 和 RA。

## 6. 重启验收与回退

配置成功后，在可到现场处理的时段执行一次 `reboot`。重连后按顺序运行：

```sh
uci get network.wan.proto
ip -4 addr show dev ipsec0
ubus call network.interface.ipsec_server status | grep '"up"'
swanctl --list-conns | grep '^athena-server:'
grep 'loaded xauth secret' /tmp/ipsec-server-start.log
fw4 check
nslookup h 192.168.10.1
```

再从手机蜂窝网络测试 VPN。**正常运行不需要定时重启。**如果新接口/防火墙配置导致问题，刷机前备份可通过 LuCI 恢复；本次当前设备的即时备份还在 `/tmp/network.before-ipsec-ui`、`/tmp/firewall.before-ipsec-ui`（重启后 `/tmp` 会清空）。先停止 IPsec、恢复对应配置文件、重新加载网络与防火墙；不要在失去管理连接时盲目重复 `network restart`。
