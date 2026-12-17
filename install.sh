#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
umask 022
[ "$(id -u)" = 0 ] || { echo 'Run as root.' >&2; exit 1; }
[ -r /etc/openwrt_release ] && [ -x /sbin/procd ] || { echo 'OpenWrt with procd is required.' >&2; exit 1; }
[ -r /usr/share/libubox/jshn.sh ] || { echo 'Install jshn first (apk add jshn / opkg install jshn).' >&2; exit 1; }
[ -d /www/luci-static/resources ] && [ -d /usr/share/rpcd/acl.d ] || { echo 'Install LuCI and rpcd first.' >&2; exit 1; }
command -v start-stop-daemon >/dev/null 2>&1 || { echo 'start-stop-daemon is required for removal from LuCI.' >&2; exit 1; }
ubus -S list file 2>/dev/null | grep -q '^file$' || { echo 'Install rpcd-mod-file and restart rpcd before installation.' >&2; exit 1; }
SOURCE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STAMP=/usr/share/led-control/manual-install
FILES='etc/init.d/led-control usr/libexec/led-control usr/libexec/led-control-remove usr/libexec/rpcd/led-control usr/share/rpcd/acl.d/luci-app-led-control.json usr/share/luci/menu.d/luci-app-led-control.json'
if command -v apk >/dev/null 2>&1 && apk info -e luci-app-led-control >/dev/null 2>&1; then
	echo 'Managed APK is installed. Update it through apk instead.' >&2; exit 1
fi
if command -v opkg >/dev/null 2>&1 && opkg status luci-app-led-control 2>/dev/null | grep -q '^Status:.* installed'; then
	echo 'Managed IPK is installed. Update it through opkg instead.' >&2; exit 1
fi
if [ ! -f "$STAMP" ]; then
	for file in $FILES; do
		[ ! -e "/$file" ] || { echo "Existing file /$file; refusing to overwrite an unknown installation." >&2; exit 1; }
	done
	[ ! -e /www/luci-static/resources/view/led-control/settings.js ] || { echo 'Existing LuCI view; refusing to overwrite.' >&2; exit 1; }
fi

# Migrate the previous name only when its installation is positively identified.
# Its helper restores LEDs first; its old conffile is imported and then retired.
MIGRATION=
if command -v apk >/dev/null 2>&1 && apk info -e luci-app-led-night >/dev/null 2>&1; then
	echo 'Remove the old luci-app-led-night APK before installing LED-Control.' >&2; exit 1
fi
if command -v opkg >/dev/null 2>&1 && opkg status luci-app-led-night 2>/dev/null | grep -q '^Status:.* installed'; then
	echo 'Remove the old luci-app-led-night IPK before installing LED-Control.' >&2; exit 1
fi
if [ -e /etc/init.d/led-night ] && [ ! -f /usr/share/led-night/manual-install ]; then
	echo 'Unknown legacy installation; refusing to run two LED controllers.' >&2; exit 1
fi
if [ -f /etc/config/led-night ]; then
	MIGRATION=$(mktemp /tmp/led-control-migration.XXXXXX)
	chmod 600 "$MIGRATION"
	cp /etc/config/led-night "$MIGRATION"
fi
if [ -f /usr/share/led-night/manual-install ]; then
	[ -x /usr/share/led-night/uninstall.sh ] || { echo 'Legacy uninstaller is missing.' >&2; exit 1; }
	sh /usr/share/led-night/uninstall.sh
	rm -f /var/run/led-night-removal/config.saved
	rmdir /www/luci-static/resources/view/led-night /usr/share/led-night 2>/dev/null || true
fi
if [ -x /etc/init.d/led-control ]; then /etc/init.d/led-control stop; fi
for file in $FILES; do
	mkdir -p "$(dirname "/$file")"
	cp "$SOURCE/root/$file" "/$file"
	chmod 644 "/$file"
done
mkdir -p /etc/config /www/luci-static/resources/view/led-control /usr/share/led-control
if [ ! -e /etc/config/led-control ]; then
	if [ -n "$MIGRATION" ]; then
		cp "$MIGRATION" /etc/config/led-control
	else
		cp "$SOURCE/root/etc/config/led-control" /etc/config/led-control
	fi
fi
cp "$SOURCE/htdocs/luci-static/resources/view/led-control/settings.js" /www/luci-static/resources/view/led-control/settings.js
cp "$SOURCE/uninstall.sh" /usr/share/led-control/uninstall.sh
chmod 755 /www/luci-static/resources/view/led-control /usr/share/led-control
chmod 644 /www/luci-static/resources/view/led-control/settings.js
chmod 600 /etc/config/led-control
printf '0.2.0\n' > "$STAMP"
chmod 755 /etc/init.d/led-control /usr/libexec/led-control /usr/libexec/led-control-remove /usr/libexec/rpcd/led-control /usr/share/led-control/uninstall.sh
/etc/init.d/led-control enable
/etc/init.d/led-control start
if [ -n "$MIGRATION" ]; then
	rm -f /etc/config/led-night
	rm -f "$MIGRATION"
	echo 'Previous schedule migrated from luci-app-led-night.'
fi
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache
rm -rf /tmp/luci-modulecache
echo 'Installed. Refresh LuCI: System -> LED-Control.'
echo 'On a fresh installation LED control is disabled until enabled in LuCI.'
