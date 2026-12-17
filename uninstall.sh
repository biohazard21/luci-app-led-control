#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
[ "$(id -u)" = 0 ] || { echo 'Run as root.' >&2; exit 1; }
[ -f /usr/share/led-control/manual-install ] || { echo 'Not a manual installation; use apk/opkg remove or the LuCI button.' >&2; exit 1; }
exec /usr/libexec/led-control-remove sync
