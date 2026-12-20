#!/bin/bash

# 安装和更新软件包 (带重试机制)
UPDATE_PACKAGE() {
    local PKG_NAME=$1
    local PKG_REPO=$2
    local PKG_BRANCH=$3
    local PKG_SPECIAL=$4

    # 清理旧的包
    read -ra PKG_NAMES <<< "$PKG_NAME"
    for NAME in "${PKG_NAMES[@]}"; do
        find feeds/luci/ feeds/packages/ package/ -maxdepth 3 -type d \( -name "$NAME" -o -name "luci-*-$NAME" \) -exec rm -rf {} + 2>/dev/null
    done

    # 解析仓库地址
    if [[ $PKG_REPO == http* ]]; then
        local REPO_NAME=$(basename "$PKG_REPO" .git)
    else
        local REPO_NAME=$(echo "$PKG_REPO" | cut -d '/' -f 2)
        PKG_REPO="https://github.com/$PKG_REPO.git"
    fi

    # 克隆仓库 (最多重试3次)
    local RETRY=3
    local COUNT=0
    while [ $COUNT -lt $RETRY ]; do
        echo "克隆 $PKG_REPO (第 $((COUNT+1))/$RETRY 次)..."
        if git clone --depth=1 --single-branch --branch "$PKG_BRANCH" "$PKG_REPO" "package/$REPO_NAME"; then
            echo "✓ $REPO_NAME 克隆成功"
            break
        else
            echo "克隆失败，5 秒后重试..."
            sleep 5
            COUNT=$((COUNT+1))
        fi
    done

    if [ ! -d "package/$REPO_NAME" ]; then
        echo "✗ 错误: 克隆失败 $PKG_REPO"
        return 1
    fi

    # 根据类型处理包
    case "$PKG_SPECIAL" in
        "pkg")
            for NAME in "${PKG_NAMES[@]}"; do
                find "./package/$REPO_NAME" -maxdepth 3 -type d \( -name "$NAME" -o -name "luci-*-$NAME" \) -print0 | \
                    xargs -0 -I {} cp -rf {} ./package/ 2>/dev/null
            done
            rm -rf "./package/$REPO_NAME/"
            ;;
        "name")
            rm -rf "./package/$PKG_NAME"
            mv -f "./package/$REPO_NAME" "./package/$PKG_NAME"
            ;;
    esac
}

# =======================================================
# 1. 安装插件包 (argon 和 openclash 由 Packages.sh 安装，此处不重复)
# =======================================================

# IPSec 服务器 + Web 管理 + TurboAcc
UPDATE_PACKAGE "luci-app-ipsec-server \
                luci-app-webadmin \
                luci-app-turboacc \
                " "https://github.com/kenzok8/jell" "main" "pkg"

# iStore 应用商店
UPDATE_PACKAGE "taskd luci-lib-xterm luci-lib-taskd luci-app-store" "https://github.com/linkease/istore" "main" "pkg"

# 网络测试 + Socat
UPDATE_PACKAGE "speedtest-cli luci-app-netspeedtest \
                 luci-app-socat \
                 " "https://github.com/sbwml/openwrt_pkgs.git" "main" "pkg"

# 打印服务 CUPS
UPDATE_PACKAGE "cups luci-app-cupsd \
                 " "https://github.com/fichenx/openwrt-package" "main" "pkg"

# 高级功能插件
UPDATE_PACKAGE "luci-app-advanced" "https://github.com/sirpdboy/luci-app-advanced" "master"

# 带宽监控 bandix
UPDATE_PACKAGE "openwrt-bandix" "timsaya/openwrt-bandix" "main"
UPDATE_PACKAGE "luci-app-bandix" "timsaya/luci-app-bandix" "main"

# 网络唤醒 WolPlus
UPDATE_PACKAGE "luci-app-wolplus" "VIKINGYFY/packages" "main"

# Tailscale 组网
UPDATE_PACKAGE "luci-app-tailscale" "asvow/luci-app-tailscale" "main"

# AX6600: Nginx site, certificate and log management in LuCI.
# Pin to a release tag so an upstream change cannot silently alter the build.
if [[ $WRT_CONFIG == *"ax6600"* ]]; then
    UPDATE_PACKAGE "luci-app-nginx-manager" "hello-yunshu/luci-app-nginx-manager" "v1.8.14-3"
fi

# =======================================================
# 2. 追加 .config 配置项
# =======================================================

# Shared packages used by both router targets.
provided_config_lines=(
    "CONFIG_PACKAGE_luci-app-webadmin=y"
    "CONFIG_PACKAGE_luci-app-filemanager=y"
    "CONFIG_PACKAGE_luci-theme-argon=y"
    "CONFIG_PACKAGE_luci-app-argon-config=y"
    "CONFIG_PACKAGE_luci-app-ipsec-server=y"
    "CONFIG_PACKAGE_luci-app-socat=y"
    "CONFIG_PACKAGE_luci-app-openclash=y"
    "CONFIG_PACKAGE_luci-app-wolplus=y"
    "CONFIG_PACKAGE_luci-app-advanced=y"
    "CONFIG_PACKAGE_luci-app-turboacc=y"
    "CONFIG_PACKAGE_luci-app-tailscale=y"
)

# Device-specific additions. AX6600 is Qualcomm IPQ6018, so keep MTK-only
# radio initialization out of its image and enable the NSS SQM integration.
[[ $WRT_CONFIG == *"ax6600"* ]] && provided_config_lines+=(
    "CONFIG_PACKAGE_nginx-ssl=y"
    "CONFIG_PACKAGE_luci-app-nginx-manager=y"
    "CONFIG_PACKAGE_luci-app-sqm=y"
    "CONFIG_PACKAGE_luci-i18n-sqm-zh-cn=y"
    "CONFIG_PACKAGE_sqm-scripts-nss=y"
    "CONFIG_ATH11K_THERMAL=y"
    "CONFIG_PACKAGE_luci-app-samba4=y"
    "CONFIG_PACKAGE_taskd=y"
    "CONFIG_PACKAGE_luci-lib-taskterm=y"
    "CONFIG_PACKAGE_luci-lib-xterm=y"
    "CONFIG_PACKAGE_luci-app-store=y"
)

for line in "${provided_config_lines[@]}"; do
    echo "$line" >> .config
done

# Keep the optional L2TP daemon explicit. The LuCI app's dependency metadata
# supplies its IPsec implementation; xl2tpd is only needed when L2TP is used.
# xl2tpd declares ppp-mod-pppol2tp as a dependency in the OpenWrt package
# definition, so selecting xl2tpd is sufficient; avoid forcing an unknown
# virtual/config symbol for the pppol2tp kernel module.
if find package/feeds/ package/ -type f -path '*/xl2tpd/Makefile' -print -quit | grep -q .; then
    echo "CONFIG_PACKAGE_xl2tpd=y" >> .config
fi

# Fail early if the essential LuCI packages were not fetched from their feeds.
required_packages=(luci-app-ipsec-server luci-app-openclash)
[[ $WRT_CONFIG == *"ax6600"* ]] && required_packages+=(luci-app-nginx-manager)
for package in "${required_packages[@]}"; do
    if ! find package/feeds/ package/ -type f -path "*/${package}/Makefile" -print -quit | grep -q .; then
        echo "ERROR: required package ${package} was not found"
        exit 1
    fi
done

# =======================================================
# 3. 源码补丁和修复
# =======================================================

# The owrt branch lists nf_conntrack_bridge.ko in both kmod-nft-bridge
# (include/netfilter.mk) and kmod-nf-conntrack-bridge (modules/netfilter.mk).
# firewall4 needs the latter while NSS Wi-Fi needs kmod-nft-bridge. Keep both
# packages and let the dedicated conntrack package own the module.
if grep -q 'nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE' include/netfilter.mk; then
    sed -i '/nf_add,NFT_BRIDGE,CONFIG_NF_CONNTRACK_BRIDGE/d' include/netfilter.mk
fi

# Keep LuCI on uhttpd port 80. Nginx's default LAN site otherwise takes 80/443.
if [[ $WRT_CONFIG == *"ax6600"* ]]; then
    install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_nginx_site_ports.sh" "package/base-files/files/etc/uci-defaults/99_nginx_site_ports"
    install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_ipsec_network_defaults.sh" "package/base-files/files/etc/uci-defaults/99_ipsec_network_defaults"
    install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_ipsec_network_defaults.sh" "package/base-files/files/usr/sbin/ax6600-ipsec-setup"
fi

# 网络接口获取函数修复
find ./ -name "getifaddr.c" -exec sed -i 's/return 1;/return 0;/g' {} \;

# ttyd 免密登录
install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_ttyd-nopass.sh" "package/base-files/files/etc/uci-defaults/99_ttyd-nopass"

# argon 主题设为默认
install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_set_argon_primary" "package/base-files/files/etc/uci-defaults/99_set_argon_primary"

# dropbear 配置修复
install -Dm755 "${GITHUB_WORKSPACE}/Scripts/99_dropbear_setup.sh" "package/base-files/files/etc/uci-defaults/99_dropbear_setup"

# Shared AX6000/AX6600 mDNS-to-DHCP name discovery and LuCI page.
if [[ $WRT_CONFIG == *"ax6600"* || $WRT_CONFIG == *"ax6000"* ]]; then
    install -Dm755 "${GITHUB_WORKSPACE}/Scripts/discover_dhcp_names.py" "package/base-files/files/usr/bin/discover-dhcp-names"
    install -Dm755 "${GITHUB_WORKSPACE}/Scripts/device-names-schedule" "package/base-files/files/usr/bin/device-names-schedule"
    install -Dm644 "${GITHUB_WORKSPACE}/Scripts/device_names_controller.lua" "package/base-files/files/usr/lib/lua/luci/controller/device_names.lua"
    install -Dm644 "${GITHUB_WORKSPACE}/Scripts/device_names_cbi.lua" "package/base-files/files/usr/lib/lua/luci/model/cbi/device_names.lua"
    install -Dm644 "${GITHUB_WORKSPACE}/Scripts/device_names_menu.json" "package/base-files/files/usr/share/luci/menu.d/luci-app-device-names.json"
fi

# 强制解锁无线限值 (国家码/DFS/功率)
sed -i 's/REGDOMAIN_GLOBAL/REGDOMAIN_US/g' package/kernel/mac80211/files/lib/wifi/mac80211.sh

# Makefile 版本修复
if [ -f ./package/v2ray-geodata/Makefile ]; then
    sed -i 's/VER)-\$(PKG_RELEASE)/VER)-r\$(PKG_RELEASE)/g' ./package/v2ray-geodata/Makefile
fi
if [ -f ./package/luci-app-openclash/Makefile ]; then
    sed -i '/^PKG_VERSION:=/a PKG_RELEASE:=1' ./package/luci-app-openclash/Makefile
fi
if [ -f ./package/luci-app-quickstart/Makefile ]; then
    sed -i -E 's/PKG_VERSION:=([0-9]+\.[0-9]+\.[0-9]+)-([0-9]+)/PKG_VERSION:=\1\nPKG_RELEASE:=\2/' ./package/luci-app-quickstart/Makefile
fi

# cmake 版本兼容 (只执行一次)
if ! grep -q "CMAKE_POLICY_VERSION_MINIMUM" include/cmake.mk; then
    echo 'CMAKE_OPTIONS += -DCMAKE_POLICY_VERSION_MINIMUM=3.5' >> include/cmake.mk
fi

# ddns-go 启动脚本替换
if [ -f ./package/luci-app-ddns-go/ddns-go/file/ddns-go.init ]; then
    cp ${GITHUB_WORKSPACE}/Scripts/ddns-go.init ./package/luci-app-ddns-go/ddns-go/file/ddns-go.init
    chmod +x ./package/luci-app-ddns-go/ddns-go/file/ddns-go.init
    echo "ddns-go.init replaced."
fi

# IPSec 服务器 init 脚本替换
if [ -f ./package/luci-app-ipsec-server/root/etc/init.d/luci-app-ipsec-server ]; then
    if [[ $WRT_CONFIG == *"ax6600"* ]]; then
        cp "${GITHUB_WORKSPACE}/Scripts/99_ipsec_swanctl.sh" ./package/luci-app-ipsec-server/root/etc/init.d/luci-app-ipsec-server
    else
        cp "${GITHUB_WORKSPACE}/Scripts/99_fix_ipsec_server.sh" ./package/luci-app-ipsec-server/root/etc/init.d/luci-app-ipsec-server
    fi
    chmod +x ./package/luci-app-ipsec-server/root/etc/init.d/luci-app-ipsec-server
    # LuCI Save & Apply must reload the non-procd service when its UCI file changes.
    mkdir -p ./package/luci-app-ipsec-server/root/usr/share/ucitrack
    cat > ./package/luci-app-ipsec-server/root/usr/share/ucitrack/luci-app-ipsec-server.json <<'EOF'
{"config":"luci-app-ipsec-server","init":"luci-app-ipsec-server"}
EOF
    echo "ipsec-server.init replaced."
fi

# The upstream page checks `pgrep ipsec`, which also matches a swanctl-owned
# charon path (/usr/lib/ipsec/charon) even when this server is disabled.
IPSEC_CONTROLLER=./package/luci-app-ipsec-server/luasrc/controller/ipsec-server.lua
if [ -f "$IPSEC_CONTROLLER" ]; then
    if [[ $WRT_CONFIG == *"ax6600"* ]]; then
        python3 "${GITHUB_WORKSPACE}/Scripts/fix_ipsec_status.py" "$IPSEC_CONTROLLER" --swanctl
    else
        python3 "${GITHUB_WORKSPACE}/Scripts/fix_ipsec_status.py" "$IPSEC_CONTROLLER"
    fi
fi

# =======================================================
# 4. 自动下载 Clash 内核
# =======================================================

if [ -d ./package/luci-app-openclash ]; then
    echo "下载 Clash Meta 内核 (arm64)..."
    mkdir -p package/base-files/files/etc/openclash/core/
    if wget -q -O clash-linux-arm64.tar.gz https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-arm64.tar.gz; then
        if tar -xzf clash-linux-arm64.tar.gz; then
            mv clash package/base-files/files/etc/openclash/core/clash_meta
            chmod +x package/base-files/files/etc/openclash/core/clash_meta
            echo "✓ Clash Meta 内核安装成功"
        else
            echo "✗ Clash 内核解压失败"
        fi
    else
        echo "✗ Clash 内核下载失败，编译后可手动安装"
    fi
    rm -f clash-linux-arm64.tar.gz
fi

# =======================================================
# 5. Docker 修复 (仅当配置启用时执行)
# =======================================================

if grep -q "luci-app-dockerman" .config 2>/dev/null; then
    echo "Docker 已启用，开始修复编译依赖..."

    # 清理残留
    rm -rf package/feeds/luci/luci-app-dockerman package/feeds/luci/luci-lib-docker
    rm -rf package/luci-app-dockerman package/luci-lib-docker

    # 克隆 dockerman 和 lib-docker
    git clone --depth 1 https://github.com/lisaac/luci-app-dockerman.git temp_dockerman
    mv temp_dockerman/applications/luci-app-dockerman package/luci-app-dockerman
    rm -rf temp_dockerman

    git clone --depth 1 https://github.com/lisaac/luci-lib-docker.git temp_libdocker
    if [ -d "temp_libdocker/collections/luci-lib-docker" ]; then
        mv temp_libdocker/collections/luci-lib-docker package/luci-lib-docker
    else
        mv temp_libdocker package/luci-lib-docker
    fi
    rm -rf temp_libdocker

    # 移除 cgroupfs-mount 依赖
    if [ -f "package/luci-app-dockerman/Makefile" ]; then
        sed -i 's/+cgroupfs-mount //g' package/luci-app-dockerman/Makefile
        sed -i 's/+cgroupfs-mount//g' package/luci-app-dockerman/Makefile
    fi

    ./scripts/feeds install ttyd
    ./scripts/feeds install luci-lib-docker

    # Keep dockerd and docker CLI at the versions and source refs provided by
    # ImmortalWrt's packages feed. Manual overrides here can point at a tag
    # that does not exist and produce a source tree without hack/make.sh.
    echo "使用 ImmortalWrt packages feed 提供的 Docker 版本和源码"
else
    echo "Docker 未启用，跳过修复"
fi

# =======================================================
# 6. Go 工具链自动更新 (网络失败不中断编译)
# =======================================================

patch_openwrt_go() {
    local GO_MAKEFILE
    GO_MAKEFILE=$(find feeds -name "Makefile" | grep "lang/golang/golang/Makefile" | head -n 1)

    if [ -z "$GO_MAKEFILE" ]; then
        echo "未找到 Go Makefile，跳过"
        return 0
    fi

    local LATEST_VER
    LATEST_VER="$(curl -s --max-time 10 "https://go.dev/VERSION?m=text" | head -n 1 | tr -d '[:space:]' | sed 's/^go//')"

    if [ -z "$LATEST_VER" ]; then
        echo "⚠ 无法获取 Go 最新版本 (网络问题)，使用源码默认版本"
        return 0
    fi

    local CUR_VER
    CUR_VER=$(grep "^PKG_VERSION:=" "$GO_MAKEFILE" | cut -d= -f2)
    echo "Go: 当前 $CUR_VER → 最新 $LATEST_VER"

    if [ "$CUR_VER" == "$LATEST_VER" ]; then
        echo "✓ Go 版本已最新"
        return 0
    fi

    echo "下载 Go 源码计算 SHA256..."
    local NEW_HASH
    NEW_HASH=$(curl -sL --max-time 120 "https://go.dev/dl/go${LATEST_VER}.src.tar.gz" | sha256sum | awk '{print $1}')

    if [ -z "$NEW_HASH" ] || [ ${#NEW_HASH} -ne 64 ]; then
        echo "⚠ Go SHA256 计算失败，使用源码默认版本"
        return 0
    fi

    sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=$LATEST_VER/" "$GO_MAKEFILE"
    sed -i "s/^PKG_HASH:=.*/PKG_HASH:=$NEW_HASH/" "$GO_MAKEFILE"
    echo "✓ Go 工具链已更新到 $LATEST_VER"
}

patch_openwrt_go || echo "⚠ Go 补丁跳过，不影响编译"

# =======================================================
# 7. 创建初始化脚本 (首次启动执行)
# =======================================================

if [[ "$WRT_CONFIG" == "redmi-router-ax6000" ]]; then
    mkdir -p package/base-files/files/etc/uci-defaults/
    cat <<'INIT_EOF' > package/base-files/files/etc/uci-defaults/99-redmi-ax6000-wifi
#!/bin/sh

# MT7986 / Redmi AX6000 radio defaults. These are deliberately generated
# only for this MediaTek target and preserve the user's ability to change them.
uci -q set wireless.radio0.country='US'
uci -q set wireless.radio0.channel='11'
uci -q set wireless.radio0.htmode='HE40'
uci -q set wireless.radio0.mu_beamformer='1'
uci -q set wireless.radio0.doth='0'
uci -q set wireless.radio1.country='US'
uci -q set wireless.radio1.channel='149'
uci -q set wireless.radio1.htmode='HE160'
uci -q set wireless.radio1.mu_beamformer='1'
uci -q set wireless.radio1.vht_mu_mimo='1'
uci -q set wireless.radio1.he_mu_edca='1'
uci -q set wireless.radio1.doth='0'
uci commit wireless

exit 0
INIT_EOF
    chmod +x package/base-files/files/etc/uci-defaults/99-redmi-ax6000-wifi
fi

# =======================================================
# 8. 切换回工作目录
# =======================================================

cd "$GITHUB_WORKSPACE/wrt/"
echo "diy.sh 执行完成，当前目录: $(pwd)"
