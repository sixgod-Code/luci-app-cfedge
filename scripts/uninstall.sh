#!/bin/sh
# Clean uninstaller for luci-app-cfedge (pass --purge to also remove /etc/config/cfedge & state)
set -eu

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

echo "[cfedge] Uninstalling luci-app-cfedge..."

if [ -x /etc/init.d/cfedge ]; then
	/etc/init.d/cfedge stop >/dev/null 2>&1 || true
	/etc/init.d/cfedge disable >/dev/null 2>&1 || true
fi

rm -f \
	/etc/init.d/cfedge \
	/etc/uci-defaults/99-cfedge \
	/usr/bin/cfedge \
	/usr/lib/cfedge/cfedge.sh \
	/usr/libexec/rpcd/luci.cfedge \
	/usr/share/luci/menu.d/luci-app-cfedge.json \
	/usr/share/rpcd/acl.d/luci-app-cfedge.json \
	/tmp/cfedge.log \
	/var/run/cfedge.pid

rm -rf \
	/usr/lib/cfedge \
	/www/luci-static/resources/view/cfedge \
	/var/run/cfedge.lock

if [ "$PURGE" = "1" ]; then
	rm -f /etc/config/cfedge
	rm -rf /etc/cfedge
	if [ -f /etc/sysupgrade.conf ]; then
		grep -Fv -e '/etc/config/cfedge' -e '/etc/cfedge/' /etc/sysupgrade.conf > /tmp/sysupgrade.conf.cfedge.tmp 2>/dev/null || true
		mv /tmp/sysupgrade.conf.cfedge.tmp /etc/sysupgrade.conf
	fi
	echo "[cfedge] Purged config, state, and sysupgrade entries."
else
	echo "[cfedge] Kept /etc/config/cfedge (use --purge to remove)."
fi

/etc/init.d/rpcd restart >/dev/null 2>&1 || true
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/ 2>/dev/null || true

echo "[cfedge] Uninstalled cleanly."
