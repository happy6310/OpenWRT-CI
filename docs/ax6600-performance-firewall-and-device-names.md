# 雅典娜 AX6600：性能、分区防火墙与设备名称配置

本指南接续 [AX6000 迁移指南](ax6000-to-ax6600-main-router.md)。先核对现状，再在雅典娜接管拨号后逐项配置。**本节表格是 2026-12-19 的历史快照，不代表当前固件。**关于最新的 IPsec、ipsec0、防火墙、DNS、DHCP 实测差异和具体操作，请先看 [2026-12-20 双路由对照迁移指南](ax6000-to-ax6600-ipsec-firewall-dns-dhcp.md)。

## 1. 实测现状与固件区别

| 项目 | 雅典娜当前固件与运行状态 | 结论 |
| --- | --- | --- |
| 设备、内核 | RE-CS-02，ImmortalWRT `r0-8207f64`，内核 6.18.67 | 是 `qualcommax/ipq60xx` 固件；不能复制红米的无线、网口配置。 |
| WAN / LAN | WAN `192.168.31.174/24`，LAN `192.168.10.1/24`；WAN 实际协商 **1000Mb/s** | 目前链路受红米的千兆 LAN 限制。雅典娜直连光猫后再核对 WAN 是否协商 2.5Gbps。 |
| 流量分载 | firewall4 软/硬件 flow offloading 均为 `1`，nft flowtable 带 `offload` 标记；TurboACC 的软/硬件/SFE 开关均为 `1` | 配置开关不是实际吞吐证明。不要叠加更多加速器；切主路由后用同一测试方法逐项比较。 |
| Wi-Fi 卸载 | `ath11k` 的 `nss_offload=Y`，`nss_wifi_drv` 已加载 | 证实无线卸载组件存在；**不能据此推断 PPPoE/NAT 全链路由 NSS 加速**。当前没有查到 `qca-nss-drv`/ECM 已安装。 |
| QoS / CPU | SQM 配置指向不存在的旧 `eth1`、且 `enabled=0`；QCA PPE QoS `active=0`；CPU 调速器 `schedutil`，packet steering `0` | 旧 SQM 条目不可直接启用。默认先保留 CPU 和 steering；QoS 应在量出满载延迟后再选一种方案。 |
| 无线 | 两个 5G 射频分别 HE80/HE160，一个 2.4G 射频 HE40；三个信道均配置为 `auto`，国家码为 `US` | 按实际使用地设置合法地区。HE160、DFS 和自动选信道要在客户端上验证稳定性；2.4G 拥挤时优先试 HE20。 |
| IPv6 | 雅典娜当前没有全局 IPv6 地址/委派前缀；红米实际运行的动态 `wan_6` 获得 **/60** 前缀 | 切拨号后检查雅典娜的动态 `wan_6`，再给各网段各分配 /64；不能只看未运行的静态 `wan6`。 |
| 存储 | `/overlay` 约 1.9GiB，使用约 101MiB；数据盘 `/mnt/storage` 约 109GiB | 软件及配置留在 overlay，SMB 文件留在数据盘。当前没有容量压力。 |
| OpenClash / IPsec | 雅典娜 OpenClash 和 IPsec 目前都关闭 | 切换主路由后再按实际规则测试，不能用当前直连测速推断启用后的性能。 |

### 仓库为 AX6600 单独准备了什么

| 来源 | AX6600 专项内容 | 与当前已刷固件的关系 |
| --- | --- | --- |
| `Config/jdcloud_ax6600.txt` | RE-CS-02 设备目标、1GiB 根文件系统、TurboACC、CPU 调速页面、链路诊断 `ethtool`、Python/requests、去掉 Docker | 当前已验证 `ethtool`、ath11k 固件、CPU 调速页面已安装。无线固件的手动指定行目前是注释，实际安装版本来自构建结果；选项仍要以构建后的 `.config` 和设备实际安装包为准。 |
| `Scripts/diy.sh` | AX6600 专用 `luci-app-sqm`、`sqm-scripts-nss`、无线温控、Samba/iStore；IPsec 使用 `swanctl` 脚本 | 当前设备有 LuCI SQM，但仅查到普通 `sqm-scripts`，**没有查到 `sqm-scripts-nss`**。`Scripts/Settings.sh` 还关闭了对应 feed，未来构建是否真包含 NSS SQM 需检查产物 `.config` 与已安装包。仓库 12 月 19 日的 IPsec 修复已在当前设备热部署并实测，重新刷入未来固件时才会由构建脚本自动带入。 |
| `.github/workflows/OWRT-JDCLOUD-AX6600.yml` | 从 `VIKINGYFY/immortalwrt` 的 `owrt` 分支编译，默认 LAN `192.168.10.1` | 仓库最新提交不等于设备已经升级；刷机前对照 Actions 产物日期和固件 revision。 |

注意：仓库的构建脚本强制把无线监管域改为 `US`，当前设备也显示 `US`。这应在下一次固件维护时改成实际使用地区，并重新验证可用信道和功率，不要把越区功率当作性能优化。

## 2. 切主路由后的性能配置顺序

1. **先确认物理瓶颈。**光猫 2.5G 网口接雅典娜 2.5G WAN，设置 PPPoE 后运行 `ethtool wan`，要求 `Speed: 2500Mb/s`、全双工。若仍为 1000Mb/s，先检查光猫网口、网线和协商，再动软件参数。雅典娜普通有线 LAN 端口为千兆；单个千兆客户端不会测出 2000M。
2. **建立基线。**先关闭 OpenClash 和 SQM，在同一台有线或近距离 Wi-Fi 设备上分别测下载、上传和满载延迟；再开启 OpenClash 复测。记录 WAN 速度、CPU 使用率、设备数量和测试时间。代理连接、IPsec、路由器本机发起的流量不一定走 flowtable。
3. **保持当前 CPU `schedutil` 与 packet steering `0`。**只有测速发现 CPU 明显成为瓶颈，再一次只改一个选项复测；不建议长期锁最高频率来追一个无法稳定复现的峰值。
4. **清理旧 SQM 概念。**当前 SQM 的 `eth1` 已不是雅典娜 WAN，不能直接打开。2G 线路优先保持 SQM 关闭，先观察满载延迟；如确有排队延迟，再核对新版固件是否实际安装 `sqm-scripts-nss`，选 PPPoE 运行接口并按实测速率设上下行。SQM、PPE QoS 和其他限速方案一次只启用一种。
5. **无线按稳定性调。**三射频先维持现状；若 2.4G 智能家居掉线或速率波动，把 2.4G 改 HE20 并选较空的 1/6/11 信道。若 5G HE160 客户端不支持、DFS 切信道或连接不稳，改 HE80 比强求 160MHz 更有用。三个射频保留不同 SSID 便于定位问题，稳定后再决定是否合并名称。
6. **IPv6 单独验收。**PPPoE 成功后在动态 `wan_6` 核对前缀；若仍获得 /60，可给主 LAN、IoT、访客各分一个 /64。先确认 IPv4 和 IPv6 的防火墙都限制跨区访问，再开放客户端 IPv6；不要以关闭 IPv6 代替排查规则。

只读检查命令：

```sh
ethtool wan | grep -E 'Speed:|Duplex:|Link detected:'
uci show firewall | grep flow_offloading
nft list flowtables
cat /sys/module/ath11k/parameters/nss_offload
uci show sqm | grep -E '\.(enabled|interface|download|upload)='
ubus call network.interface dump | grep -E '"interface"|"ipv6-prefix"|"mask"' | head -40
```

`nft list flowtables` 只说明 flowtable 已创建；是否带来收益要结合吞吐、延迟和 CPU 实测。参考 [OpenWrt flow offloading 文档](https://openwrt.org/docs/guide-user/firewall/firewall_configuration) 与 [NSS 项目的注意事项](https://github.com/qosmio/openwrt-ipq)。

## 3. 防火墙分区方案

### 目标网段

| 区域 | 建议地址 | 设备 | 到互联网 | 到其他区域 |
| --- | --- | --- | --- | --- |
| `lan` 主网/管理 | `192.168.10.0/24`，网关 `.1` | 电脑、手机、NAS、路由器管理 | 允许 | 可按需访问 IoT 中指定设备/端口；可访问 SMB。 |
| `iot` 智能设备 | `192.168.20.0/24`，网关 `.1` | 家电、音箱、摄像头等 | 允许 | 默认拒绝到 `lan`、`guest` 和路由器管理界面；仅允许 DHCP、DNS，必要时 NTP。 |
| `guest` 访客 | `192.168.30.0/24`，网关 `.1` | 临时访客 | 允许 | 拒绝到 `lan`、`iot`、SMB、路由器管理界面；允许 DHCP、DNS。 |
| `ipsecserver` | 当前 `192.168.100.0/24` | 将来的 VPN 客户端 | 按需要 | 只允许访问明确需要的主网地址/端口。 |

这些网段避开当前红米上游的 `192.168.31.0/24`。**仅把 IP 改到不同网段并不会隔离设备**；要有不同的接口/SSID 和 firewall4 区域。若有线设备需要独立区域，再增加 DSA bridge VLAN 和支持 VLAN 的交换机；这一步容易断开管理口，先从无线 IoT/访客 SSID 做起。可参考 [OpenWrt 访客 Wi-Fi 配置](https://openwrt.org/docs/guide-user/network/wifi/guestwifi/configuration_webinterface)。

### 在 LuCI 中实施

1. 先下载雅典娜配置备份，保持现有主 Wi-Fi/`lan` 不动。从主网设备登录 `192.168.10.1` 操作。
2. **网络 → 接口 → 添加新接口**：创建 `iot`，协议静态地址 `192.168.20.1/24`；创建 `guest`，地址 `192.168.30.1/24`。无线专用接口暂不绑定现有 `br-lan` 的 LAN 端口。
3. 在两个新接口各自的 **DHCP 服务器** 开启 DHCPv4，动态池可保持 `.100` 起。IPv6 先按第 2 节核对前缀；未拿到前缀前不要照搬主网的 RA `hybrid` 配置。
4. **网络 → 无线**：在 2.4G 射频新增一个 IoT SSID，关联 `iot`；有访客需求时在 5G 射频新增访客 SSID，关联 `guest`。不能把新 SSID 继续关联 `lan`，否则仍可访问主网。访客可再启用“客户端隔离”，但它不能代替区域间防火墙。
5. **网络 → 防火墙 → 区域**：分别为 `iot`、`guest` 建区域，`input=REJECT`、`output=ACCEPT`、`forward=REJECT`，只设 `iot → wan` 和 `guest → wan` 转发。不要创建 `iot → lan` 或 `guest → lan` 的整区转发。
6. 在 **通信规则** 为 `iot` 和 `guest` 分别放行到路由器本机的 DHCPv4 UDP 67、DNS TCP/UDP 53；如启用 IPv6，还需放行 DHCPv6/必要 ICMPv6 与邻居发现，不能一刀切阻断 ICMPv6。智能设备确需本地 NTP 时，单独放行 UDP 123。
7. 需要主网控制摄像头、打印机时，优先建立**源为主网指定 IP、目标为 IoT 指定 IP、指定端口**的规则。跨区 mDNS/投屏发现另作测试，不能靠放开 `iot → lan` 解决。
8. 在主网、IoT、访客各接一台设备，分别验证 IP、DNS、互联网、主网访问、路由器管理界面、SMB 和 IPv6。确认后再把旧设备批量迁移到新 SSID。

当前雅典娜 `lan` 区域对路由器本机为 `ACCEPT`；`ttyd` 绑定 `0.0.0.0`，且固件脚本把它设为**免密 root 登录**。因此**绝不能把 IoT/访客继续放在 `lan` 区域**。后续固件应移除免密 ttyd，并为路由器管理设置独立强密码。当前 Samba 匿名可读写共享 `AthenaStorage` 只绑定 `lan`；区域规则中不要让 IoT、访客直接访问它。

### IPsec 防火墙：旧快照，按最新对照指南操作

旧版检查时 `ipsecserver` 区域是 `input/forward/output=ACCEPT`，并有到整个 `lan` 与 `wan` 的转发。**2026-12-20 新固件实测 AX6600 曾缺 LuCI 网络接口 `ipsec_server` 和该区域；当天已将现有 `ipsec0` TUN 绑定为 `192.168.100.1/24`，新建受限区域和 DNS 规则。**WAN 入站与 VPN 到 LAN/WAN 的权限尚待切主路由时配置，具体见[最新对照指南](ax6000-to-ax6600-ipsec-firewall-dns-dhcp.md)。固件中的新 `swanctl` 脚本已修复**界面启停**，但尚未验证 VPN 客户端认证、拨入后路由与防火墙。

切主路由、实际配置 VPN 用户之前，再按手机蜂窝网络测试结果建立 WAN 到**路由器本机**的 UDP 500/4500（需要时 ESP）规则，并把 VPN 来源访问限制到所需主网 IP/端口。不要在当前双层 NAT 下直接把这些端口从红米暴露出去。IPsec NAT 穿越时会使用 UDP 4500，见 [strongSwan 配置文档](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html)。

## 4. 让 IP 能对应设备名称

红米当前有 **24 条** DHCPv4 租约，其中 **6 条**的主机名为 `*`，静态租约为 **0 条**；这解释了“只显示 IP、不显示名称”的主要部分。雅典娜目前只有 1 条租约，名称为 `Mac`，也没有静态租约。客户端不发送 DHCP hostname 时，路由器无法凭 IP 猜出设备名称。

建议采用以下命名规则：

1. 给要管理的设备登记 **MAC、用途、所属区域、固定 IP、英文/拼音 hostname、中文备注**。设备列表保存在自己的私有文档，不提交公开仓库；随机 MAC 的手机先在家庭 Wi-Fi 设置中固定该网络的地址模式。
2. 在雅典娜 **网络 → DHCP/DNS → 静态租约**，按设备 MAC 建租约并给稳定 IP。主网可用 `.10–.99`，IoT、访客按各自 `.10–.99` 分配；当前动态池为 `.100–.249`，避免冲突。示例：NAS `nas-home` → `192.168.10.20`，电视 `living-tv` → `192.168.20.20`。
3. **Hostname 用 ASCII 字母、数字和连字符**，例如 `living-tv`，不要直接填“客厅电视”。DNS/DHCP 主机名与中文显示名不是同一字段；中文可放在单独的设备台账，或使用管理页面确实支持的“备注”字段。红米原来填中文后不显示，不能通过把中文再次填进 hostname 来解决。参见 [dnsmasq DHCP 主机名用法](https://dnsmasq.org/docs/dnsmasq-man.html)。
4. 设备重新获取租约后，在 **状态 → 概览 → 活动 DHCP 租约** 核对名称；再从主网电脑测试 `nslookup nas-home.lan 192.168.10.1`。不使用 DHCP、手动固定 IP 的设备应另建本地 DNS 记录并维护台账；单靠 DHCP 静态租约不会发现全部设备。
5. OpenClash 接管 DNS 后，检查客户端是否仍把雅典娜作为本地域名解析入口。若 `nas-home.lan` 失效，先查 DNS 转发链路，避免把本地 `.lan` 查询送去外部 DNS。

静态租约能给设备稳定的地址和可解析的名字；LuCI 的“在线设备”列表是否显示中文备注，取决于那个页面是否读取备注字段，不能保证。需要中文可视化时保留独立设备台账，或再挑选确实支持备注显示的设备管理插件。

### 已测试的自动名称发现脚本

[发现脚本](../Scripts/discover_dhcp_names.py)读取当前 DHCP 租约，只处理主机名为 `*` 的设备：用 mDNS 反查在线 IP，接受唯一、合法的 ASCII 名称，再按 MAC 添加**只有名称、没有固定 IP**的 UCI `host` 条目。默认只预览；加 `--apply` 才写入 DHCP 配置并重新加载 dnsmasq。查不到、名字重复、已配置的 MAC 都会跳过；它不会凭 MAC 厂商或通用的 `iPhone` 猜设备身份。mDNS 反查的原理见 [Avahi 工具说明](https://man.archlinux.org/man/extra/avahi/avahi-resolve.1.en)。

2026-12-19 在仍负责拨号的红米 AX6000 上做了真实测试：在线的一条 `*` 租约查到唯一 mDNS 名称；离线的另一条被跳过。对在线设备执行 `--apply` 后，UCI 中只有 `mac`、`name`，没有 `ip`；原 IP 保持不变，LuCI 的 `getDHCPLeases` 已显示新名称，`名称.lan` 能解析到原 IP。该名称映射**留在红米当前配置中**。本测试没有更改雅典娜网络设置。

雅典娜当前固件已有 Python、Avahi 守护进程，**缺 `avahi-resolve-address` 工具**。仓库现已为下一版 AX6600 固件选入 `avahi-utils`，并把脚本安装为 `/usr/bin/discover-dhcp-names`；在当前已刷固件上手动使用前，需先安装匹配软件源的 `avahi-utils` 并复制脚本。切换主路由后，在雅典娜上先执行：

```sh
discover-dhcp-names                    # 只预览所有缺名且在线的设备
discover-dhcp-names --ip 192.168.10.X  # 只预览指定设备
discover-dhcp-names --ip 192.168.10.X --apply
uci show dhcp | grep -A2 '=host'
```

核对 LuCI 租约名称与 `nslookup 名称.lan 192.168.10.1` 后，才考虑定时自动执行；示例计划任务每 6 小时扫描一次：

```cron
0 */6 * * * /usr/bin/discover-dhcp-names --apply >>/tmp/discover-dhcp-names.log 2>&1
```

手机使用轮换的私有 Wi-Fi MAC 时，旧 MAC 映射会过时；家庭 SSID 建议改成“固定”私有地址。离线设备、禁用 mDNS 的设备、跨网段不可达的设备仍不能自动得到真实名称，需要等设备上线或人工命名。脚本生成的 UCI 记录可能包含个人设备名，**不要把 `/etc/config/dhcp` 原样提交到公开仓库**。

## 5. 验收与回退

| 阶段 | 应达到的结果 | 失败时 |
| --- | --- | --- |
| 当前双层路由 | 保持雅典娜 `192.168.10.1` 可登录，红米继续拨号 | 不动红米配置，恢复雅典娜备份。 |
| 雅典娜拨号 | WAN 2.5G 协商，IPv4 正常；动态 `wan_6` 有可委派前缀 | 先查链路和 PPPoE，暂停 QoS、Wi-Fi 调整。 |
| 性能 | 记录直连与 OpenClash 各自吞吐、满载延迟、CPU | 一次回退一个开关，回到基线。 |
| 分区 | IoT/访客可上网但不能登录路由器或访问主网/SMB | 从保留的主网 SSID 登录，撤销新区域/SSID。 |
| 名称 | 静态租约对应设备在租约页有 ASCII 名称，`.lan` 可解析 | 检查 MAC 随机化、租约更新和 DNS 链路。 |

本指南的分区和加速设置尚未在实际设备上应用。正式操作时先保留一个已验证可登录的主网连接，逐项保存、测试，最后再迁移全部设备。
