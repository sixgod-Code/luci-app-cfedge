#!/bin/sh
# Universal installer for luci-app-cfedge (supports ImmortalWrt apk & OpenWrt opkg)
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT_SRC="${SCRIPT_DIR}/../root"

if [ ! -d "$ROOT_SRC" ]; then
	echo "ERROR: root/ directory not found at ${ROOT_SRC}" >&2
	exit 1
fi

echo "[cfedge] Installing luci-app-cfedge..."

# Install all files except preserving existing /etc/config/cfedge
for rel in \
	etc/init.d/cfedge \
	etc/uci-defaults/99-cfedge \
	usr/bin/cfedge \
	usr/lib/cfedge/cfedge.sh \
	usr/libexec/rpcd/luci.cfedge \
	usr/share/luci/menu.d/luci-app-cfedge.json \
	usr/share/rpcd/acl.d/luci-app-cfedge.json \
	www/luci-static/resources/view/cfedge/overview.js \
	www/luci-static/resources/view/cfedge/settings.js \
	www/luci-static/resources/view/cfedge/vps.js \
	www/luci-static/resources/view/cfedge/worker.js
do
	src="${ROOT_SRC}/${rel}"
	dst="/${rel}"
	mkdir -p "$(dirname "$dst")"
	tr -d '\r' < "$src" > "$dst"
done

if [ ! -f /etc/config/cfedge ]; then
	mkdir -p /etc/config
	tr -d '\r' < "${ROOT_SRC}/etc/config/cfedge" > /etc/config/cfedge
	echo "[cfedge] Created default /etc/config/cfedge"
else
	echo "[cfedge] Preserved existing /etc/config/cfedge"
fi

chmod 0755 \
	/etc/init.d/cfedge \
	/etc/uci-defaults/99-cfedge \
	/usr/bin/cfedge \
	/usr/lib/cfedge/cfedge.sh \
	/usr/libexec/rpcd/luci.cfedge

chmod 0644 \
	/etc/config/cfedge \
	/usr/share/luci/menu.d/luci-app-cfedge.json \
	/usr/share/rpcd/acl.d/luci-app-cfedge.json \
	/www/luci-static/resources/view/cfedge/*.js

# Register in sysupgrade.conf so manual installs also survive upgrades cleanly
if [ -f /etc/sysupgrade.conf ]; then
	for p in /etc/config/cfedge /etc/cfedge/; do
		grep -Fqx "$p" /etc/sysupgrade.conf 2>/dev/null || printf '%s\n' "$p" >> /etc/sysupgrade.conf
	done
fi

sh /etc/uci-defaults/99-cfedge
/etc/init.d/rpcd restart >/dev/null 2>&1 || true
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/ 2>/dev/null || true

echo "[cfedge] Installation complete! Open LuCI -> 服务 -> CF 边缘优选"
