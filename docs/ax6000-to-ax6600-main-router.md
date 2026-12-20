# 红米 AX6000 迁移到雅典娜 AX6600 主路由

本指南将红米 AX6000 上的拨号、OpenClash、IPsec、DDNS 和计划任务迁到京东云雅典娜 AX6600（RE-CS-02）。目标是先让雅典娜独立上网，再逐项启用服务；迁移期间不改红米配置，以便随时接回。

**本页是总流程，配合两份步骤文档一起用：**[IPsec、DNS、DHCP 逐条命令](ax6600-ipsec-postflash-commands.md)和[OpenClash 按当前界面配置](ax6600-openclash-main-router.md)。顺序为：备份 → 核对新固件与 IPsec 预置配置 → 迁移服务私有参数 → 暂停 OpenClash → 切换 PPPoE 并测试基础网络 → 启用 IPsec WAN 规则 → 迁移 DNS/DHCP → 手机测试 IPsec → 恢复 OpenClash → 最后处理红米 AP。第 6 节才会造成短暂断网。

## 1. 当前状态与目标

下表的红米状态以 2026-12-18 为基线；2026-12-20 已复核部分 DHCP、DNS 与 IPsec 项目。雅典娜当前运行状态详见[实测对照](ax6000-to-ax6600-ipsec-firewall-dns-dhcp.md)：

| 项目 | 当前情况 |
| --- | --- |
| 红米 AX6000 | LAN `192.168.31.1`；WAN 使用 PPPoE；WAN6 使用 DHCPv6 |
| 红米上的服务 | OpenClash 和 IPsec 已启用；有 1 条端口转发、5 行计划任务 |
| 红米上的脚本 | `/root/smzdm_checkin.py`、`/root/update_ddns.sh` |
| 红米的 OpenClash 数据 | `/etc/openclash` 约 22 MB |
| 红米的 DHCP 静态条目 | 2026-12-20 实测 2 条名称/MAC 条目，均未指定固定 IP；另有 3 条 DNS 记录 |
| 雅典娜 | WAN 接红米 LAN；LAN `192.168.10.1`；电脑已连接雅典娜无线 |

目标拓扑：

```text
光猫 2.5G 网口 → 雅典娜 2.5G WAN（PPPoE、OpenClash、IPsec、DHCP）
                         ├─ 雅典娜 Wi-Fi / LAN → 家中设备
                         └─ 红米 AX6000：先断电备用；确需补覆盖时再改为有线 AP
```

**最快方案保留雅典娜 LAN `192.168.10.1/24`。**此时电脑已经在该网段，无需在切换拨号时同时更改 LAN 地址。若家中有设备或脚本写死了 `192.168.31.1`，切换完成且红米完全断开后，再按第 9 节调整。

## 2. 操作前检查

1. 找到光猫上当前连接红米 WAN 的网线，确认光猫提供 2.5G 网口。记下雅典娜当前用作 WAN 的物理网口。雅典娜只有一个 2.5G 网口，应由它连接光猫。
2. 在红米的 **网络 → 接口 → WAN** 查看 PPPoE 用户名、密码、MTU，以及是否设置了特殊 MAC 地址或 VLAN。**不要把密码发到聊天或提交到仓库。**红米当前的 WAN 设备名为 `wan`，但雅典娜应使用自己的 WAN 设备，不能复制红米的整个网络配置文件。
3. 查看红米的 Wi-Fi 名称、密码和加密方式。若想让原有手机、家电自动连接雅典娜，应在雅典娜设置相同的名称和密码；老设备对 WPA3 不兼容时，先保持原加密方式。
4. 查看红米那 1 条端口转发的用途；只有实际仍要使用的规则才在雅典娜重建。
5. 确认雅典娜当前固件有哪些组件。仓库中已选中 OpenClash、IPsec；Python、`requests` 和 `ethtool` 是后续提交才加入编译配置的，**不能仅凭仓库配置认为已刷固件也含有它们**。

可在两台设备的 **系统 → 备份/升级** 先各下载一份配置备份。红米的备份仅供查阅和回退，**不要将整份红米备份恢复到雅典娜**：网口、无线和设备专用配置不同。

## 3. 保存红米的私密数据

以下文件可能包含 PPPoE 密码、订阅链接、节点、IPsec 密钥和签到凭据。保存在电脑的私有目录，**不要放进 `OpenWRT-CI` 仓库**。

在红米 SSH 中生成系统备份及额外数据包：

```sh
sysupgrade -b /tmp/ax6000-system-backup.tar.gz
tar -czf /tmp/ax6000-private-data.tar.gz -C / \
  etc/config/network \
  etc/config/firewall \
  etc/config/openclash \
  etc/config/luci-app-ipsec-server \
  etc/openclash \
  etc/crontabs/root \
  root/smzdm_checkin.py \
  root/update_ddns.sh
ls -lh /tmp/ax6000-*-backup.tar.gz /tmp/ax6000-private-data.tar.gz
```

如果 `tar` 报某个文件不存在，先用 `ls` 确认路径，再从命令中去掉该路径重试。随后在电脑终端运行：

```sh
mkdir -p ~/router-backups
chmod 700 ~/router-backups
scp root@192.168.31.1:/tmp/ax6000-system-backup.tar.gz ~/router-backups/
scp root@192.168.31.1:/tmp/ax6000-private-data.tar.gz ~/router-backups/
chmod 600 ~/router-backups/ax6000-*.tar.gz
```

另给雅典娜下载一份它自己的配置备份。确认电脑上两个红米备份都存在后，再开始迁移。

## 4. 处理雅典娜 SSH 主机密钥提示

雅典娜刷机后，电脑访问 `192.168.10.1` 的 SSH 会提示主机密钥与旧记录不同。刷机可能重建密钥，但应先在可信的雅典娜本地管理页面、终端或串口核对新指纹，再更新电脑记录。**不要用 `StrictHostKeyChecking=no` 绕过检查。**

核对后，在电脑终端清除该地址的旧记录并重新连接：

```sh
ssh-keygen -R 192.168.10.1
ssh root@192.168.10.1
```

如果只使用 LuCI 页面迁移前两步，可暂时不处理 SSH；复制脚本和私密文件前需要解决它。

## 5. 在雅典娜上预配置服务（不断网）

此阶段仍维持“红米拨号 → 雅典娜 WAN DHCP → 雅典娜 LAN `192.168.10.1`”。

完成第 4 节的 SSH 主机密钥核对后，可把私密数据包放到雅典娜的临时目录：

```sh
# 以下两行在电脑终端运行；不要在仓库目录内解压私密备份。
scp ~/router-backups/ax6000-private-data.tar.gz root@192.168.10.1:/tmp/
ssh root@192.168.10.1

# 以下两行在雅典娜 SSH 中运行。
mkdir -p /tmp/ax6000-import
tar -xzf /tmp/ax6000-private-data.tar.gz -C /tmp/ax6000-import
```

后续只从 `/tmp/ax6000-import` 取需要的文件。`/tmp` 在重启后会清空，完成迁移后电脑上的私密备份仍应妥善保存。

### 5.1 核对固件与组件

在雅典娜 SSH 中检查：

```sh
opkg list-installed | grep -E 'openclash|ipsec|python3|requests|ethtool'
df -h /overlay
free -m
```

若当前固件缺少 Python，签到和 DDNS 脚本暂时不要启用。可先使用包含这些包的新版雅典娜固件，或在核对软件源与内核版本匹配后安装。2026-12-19 已将 IPsec 界面启停修复单独部署到当前雅典娜并完成开、关往返测试；未来固件由仓库构建脚本带入。

### 5.2 OpenClash

1. **当前雅典娜已经有 `home.yaml`、Meta 核心，OpenClash 也已启用。**先按[当前页面逐项配置文档](ax6600-openclash-main-router.md)备份并修正本机代理、旧 `192.168.31.x` 规则和节点 DNS。不要再把红米的整份 `/etc/config/openclash` 直接覆盖到雅典娜。
2. 仅当新刷固件中确实缺少原订阅/自定义文件时，再从私密备份选择性恢复 `config/`、`custom/`、`proxy_provider/`、`rule_provider/`。不复制红米的 `/etc/openclash/core/`、日志和缓存；雅典娜使用自己固件里的核心。
3. **改光猫网线前，在雅典娜 OpenClash 首页先关闭“启用”。**确认普通 DNS 仍可用；切换 PPPoE 成功且第 7 节的基础网络验收通过后再重新启用。

下面是**新刷空配置、确实需要恢复红米 OpenClash 数据时才使用**的命令；复制前确认目标固件的 OpenClash 版本可以读取旧配置。已经配置好 `home.yaml` 的当前雅典娜跳过整段：

```sh
cp -a /etc/config/openclash /etc/config/openclash.before-migration
for name in config custom proxy_provider rule_provider; do
    source_dir="/tmp/ax6000-import/etc/openclash/$name"
    if [ -d "$source_dir" ]; then
        mkdir -p "/etc/openclash/$name"
        cp -a "$source_dir/." "/etc/openclash/$name/"
    fi
done
uci set openclash.config.enable='0'
uci commit openclash
```

导入文件后在 LuCI 逐项核对订阅地址、配置文件选择和覆写开关；不要直接覆盖 AX6600 的 `/etc/config/openclash`。当前雅典娜已配置 `home.yaml`，因此此段命令不需要执行。

OpenClash 配置文件中可能包含订阅地址和节点，不要把文件内容贴进公开 Issue 或仓库。

### 5.3 IPsec 与端口转发

**此处只执行 [逐条命令文档第 1–3 步](ax6600-ipsec-postflash-commands.md)：**备份当前 AX6600、运行 `ax6600-ipsec-setup`、检查 `ipsec0`/接口/区域，再核对客户端池、PSK 和 XAuth 用户是否成功加载。当前 AX6600 已热修复并验证加载 1 个 XAuth 用户；刷入新版固件后仍须重做检查。不要把红米整份 `/etc/config/luci-app-ipsec-server` 或防火墙直接覆盖过来，也不要在双层路由阶段启用 WAN 入站规则。

**WAN UDP 500/4500 与 VPN→LAN 预置规则此时保持 `enabled=0`。**等第 6 节拨号完成、执行第 7 节时，再按逐条命令文档第 4 步打开并用手机蜂窝网络实测。红米原有的普通 NAS 端口转发是另一件事，只在确认仍需从公网访问 NAS 时单独重建。

### 5.4 DDNS 与签到脚本

这是**主路由切换完成后的可选任务**。你此前决定先保证固件有 Python 环境，私有脚本以后单独加入；首次切换时跳过本节，不影响 PPPoE、IPsec、OpenClash、DNS 或 DHCP 验收。准备迁移脚本时再执行下面步骤。

1. 从私密备份中取出两个脚本，检查里面是否写死 `192.168.31.1`、红米设备名、路径或旧 WAN 接口。确认后在雅典娜 SSH 中复制：

   ```sh
   cp /tmp/ax6000-import/root/smzdm_checkin.py /root/
   cp /tmp/ax6000-import/root/update_ddns.sh /root/
   chmod 700 /root/smzdm_checkin.py /root/update_ddns.sh
   ```

2. 雅典娜具备 `python3` 和 `python3-requests` 后，再逐个手动运行脚本，确认结果正确；不要在验证前直接导入全部计划任务。
3. 对照红米 `/etc/crontabs/root` 的 5 行任务，**只迁移仍需要的条目**。两台路由器同时执行 DDNS 更新或签到可能产生重复操作。
4. 在雅典娜接管拨号且脚本手动测试成功后，将对应任务加入 **系统 → 计划任务**，保存应用并检查下一次执行日志。

## 6. 切换拨号（会短暂断网）

此时先确认红米保持原配置、备份已下载、雅典娜的配置可登录。电脑继续连接雅典娜 Wi-Fi。

1. 从红米 WAN 拔下光猫网线，接到雅典娜的 **2.5G WAN**。红米暂时不要接回雅典娜 LAN。
2. 打开雅典娜 `http://192.168.10.1/cgi-bin/luci/`，进入 **网络 → 接口 → WAN → 编辑**，把协议改为 **PPPoE**，填入从红米核对的账号与密码，保持雅典娜自己的 WAN 设备，保存并应用。
3. 检查 **WAN6**：按红米原设置使用 DHCPv6，确认关联到拨号后的 WAN，并请求 IPv6 前缀。若页面自动生成动态 `wan_6` 接口，先查看状态，不要同时创建多套重复的 DHCPv6 客户端。
4. 在 **网络 → 接口** 确认 WAN 已取得公网 IPv4，动态 `wan_6`（或实际运行的 IPv6 接口）已取得 IPv6 地址/前缀，LAN 仍为 `192.168.10.1`。红米当前的静态 `wan6` 显示未运行，实际是动态 `wan_6` 获得 /60 前缀；雅典娜切换后也要查看运行中的接口。光猫网口应与雅典娜协商为 2.5G；可在 SSH 中用 `ethtool wan` 核对速度。

只读排查命令：

```sh
ifstatus wan
ifstatus wan6
ip -4 route
logread -e pppd | tail -30
```

若 PPPoE 未成功，先核对账号、密码、物理 WAN 口、网口链路和运营商所需的 VLAN/MAC。光猫可能仍保存旧拨号会话，可先等待或按运营商要求重启光猫。**不要在排查中修改红米配置**，以便随时回退。

## 7. 按顺序启用并验收

| 顺序 | 操作 | 通过标准 |
| --- | --- | --- |
| 1 | **OpenClash 暂停**，确认 PPPoE 已连接；测试普通网站、有线测速与 LAN 管理地址 | WAN 不再是 `192.168.31.x`；`192.168.10.1` 可管理，普通 DNS 有应答。 |
| 2 | 按[逐条命令文档第 4 步](ax6600-ipsec-postflash-commands.md)启用 IPsec WAN UDP 500/4500 与 VPN→LAN，检查 `fw4` | 三条预置规则由 `enabled=0` 变为 `1`，防火墙检查通过。先不做手机测试。 |
| 3 | 按[逐条命令文档第 5 步](ax6600-ipsec-postflash-commands.md)迁移 DNS 记录、DHCP 名称/固定 IP，再测试 NAS 和设备名 | AX6600 是唯一 DHCP 服务器；`h` 及 NAS 域名解析到新地址，设备获 `192.168.10.x`。 |
| 4 | 手机关闭 Wi-Fi，按逐条命令文档第 4 步末尾测试 IPsec | 手机获得 `192.168.100.x`，可访问允许的家中资源；日志没有认证失败。 |
| 5 | 按[OpenClash 当前配置指南](ax6600-openclash-main-router.md)清理旧网段/红米 DNS，重新启用并测试 | 国内直连与代理站点正常；本地域名、IPsec、Samba 和 Nginx 仍可访问。 |
| 6 | 检查 IPv6 | 实际运行的 IPv6 接口获得委派前缀；客户端地址与防火墙正确。 |
| 7 | 按[逐条命令文档第 6 步](ax6600-ipsec-postflash-commands.md)重启验收，连续观察 | PPPoE、DNS、DHCP、OpenClash、IPsec 自动恢复，无反复重启。 |
| 8 | **以后再做**：迁移 DDNS、签到脚本和计划任务 | 两台路由器不重复执行，域名更新日志正确。 |

雅典娜只有一个 2.5G 网口；它接光猫后，有线 LAN 仍是千兆。单台接千兆 LAN 的电脑不应按 2000M 验收，重点看多设备合计、Wi-Fi 体验和满载时的延迟。若打开 SQM 或其他流量卸载开关，应分别测速比较，不要一次改多个选项。

## 8. 回退方法

在雅典娜拨号、DNS、OpenClash 或 IPsec 任何关键环节未通过时：

1. 将光猫网线从雅典娜 WAN 拔下，接回**未改配置的红米 WAN**。
2. 连接红米原有 Wi-Fi，确认红米 `192.168.31.1` 已恢复拨号和上网。
3. 雅典娜可暂时断电；若要恢复原先双层拓扑，再将红米 LAN 接雅典娜 WAN，并把雅典娜 WAN 改回 DHCP。

整个迁移期不要清除红米配置，也不要让两台路由器同时尝试使用同一条 PPPoE 线路。

## 9. 稳定后的可选调整

### 保留原 `192.168.31.1` 网段

如果确认有设备、脚本或规则依赖原网段，先**断开红米与雅典娜的所有连接**，再将雅典娜 LAN 从 `192.168.10.1` 改成 `192.168.31.1`，应用后让电脑重新获取 DHCP 地址，并改用新地址登录。之后检查 OpenClash 访问控制、IPsec 内网访问、DDNS 脚本及设备固定 IP。**不要在雅典娜 WAN 仍接红米 `192.168.31.0/24` 时做这一步。**

### 把红米改为有线 AP

只有雅典娜无线出现覆盖盲区时才需要。先让红米与雅典娜断开，在红米上：

1. 将红米 LAN 管理地址改为 `192.168.10.2`（若雅典娜最终改回旧网段，则用 `192.168.31.2`），网关和 DNS 指向雅典娜。
2. 关闭红米 DHCPv4、DHCPv6 和 RA 服务，停用红米 PPPoE、OpenClash、IPsec、DDNS 与重复计划任务。
3. 用**雅典娜 LAN → 红米 LAN**连接；不要再用红米 WAN 产生第二层 NAT。确认客户端只从雅典娜获取地址。

房屋较小且雅典娜信号足够时，红米和 K3 直接关机备用即可。

## 参考

- [OpenWrt PPPoE 与 IPv6 配置示例](https://openwrt.org/docs/guide-user/network/wan/isp-configurations)
- [OpenWrt 有线 AP 配置指南](https://openwrt.org/docs/guide-user/network/wifi/dumbap)
- [OpenClash 默认配置与数据路径](https://github.com/vernesong/OpenClash/blob/master/luci-app-openclash/root/etc/config/openclash)
