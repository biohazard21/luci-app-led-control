#!/bin/sh
set -eu
HELPER=$1 NODE_BIN=$2 FS_HELPER=$3
LED_CONTROL_REMOVE_LIBRARY=1
export LED_CONTROL_REMOVE_LIBRARY
. "$HELPER"
JOB="$LED_CONTROL_TEST_ROOT/removal"
SAVED="$LED_CONTROL_TEST_ROOT/restore-saved"
CONFIG="$LED_CONTROL_TEST_ROOT/led-config"
MANUAL="$LED_CONTROL_TEST_ROOT/manual-stamp"
SERVICE=service_stub
STOCK_LED=stock_led_stub
ACTIONS="$LED_CONTROL_TEST_ROOT/actions"
PASS=0

mkdir() { "$NODE_BIN" "$FS_HELPER" mkdir "$@"; }
mv() { "$NODE_BIN" "$FS_HELPER" mv "$@"; }
cp() { "$NODE_BIN" "$FS_HELPER" cp "$@"; }
rmdir() {
	case "$1" in "$LED_CONTROL_TEST_ROOT"/*) "$NODE_BIN" "$FS_HELPER" rmdir "$@";; *) printf 'rmdir %s\n' "$*" >> "$ACTIONS";; esac
}
rm() {
	# Record fixed production paths, NEVER remove host system files in this test.
	printf 'rm %s\n' "$*" >> "$ACTIONS"
	for target in "$@"; do
		case "$target" in "$LED_CONTROL_TEST_ROOT"/*) "$NODE_BIN" "$FS_HELPER" rm "$target";; esac
	done
	return 0
}
service_stub() { printf 'service %s\n' "$*" >> "$ACTIONS"; return "${SERVICE_FAIL:-0}"; }
stock_led_stub() { printf 'stock-led %s\n' "$*" >> "$ACTIONS"; return "${STOCK_FAIL:-0}"; }
sleep() { if [ "${DELAY_RESTORE:-0}" = 1 ]; then "$NODE_BIN" "$FS_HELPER" rm "$SAVED/internet"; fi; }
grep() { local line; while IFS= read -r line; do case "$line" in 'Status: install ok installed') return 0;; esac; done; return 1; }
apk() {
	printf 'apk %s\n' "$*" >> "$ACTIONS"
	case "$1" in
		info) [ "$APK_PRESENT" = 1 ];;
		del) "$NODE_BIN" "$FS_HELPER" rm "$CONFIG"; return "$REMOVE_FAIL";;
		*) return 1;;
	esac
}
opkg() {
	printf 'opkg %s\n' "$*" >> "$ACTIONS"
	case "$1" in
		status) [ "$OPKG_PRESENT" = 1 ] && printf 'Status: install ok installed\n';;
		remove) "$NODE_BIN" "$FS_HELPER" rm "$CONFIG"; return "$REMOVE_FAIL";;
		*) return 1;;
	esac
}
start_worker() { printf 'worker -S -b -x /usr/libexec/led-control-remove -- worker\n' >> "$ACTIONS"; return "${SPAWN_FAIL:-0}"; }
assert_contains() {
	local content= line
	while IFS= read -r line; do content="$content$line"; done < "$1"
	case "$content" in *"$2"*) PASS=$((PASS + 1));; *) printf 'FAIL: expected <%s> in %s\n' "$2" "$1" >&2; exit 1;; esac
}
assert_absent() {
	local line
	while IFS= read -r line; do
		case "$line" in *"$2"*) printf 'FAIL: unexpected action %s\n' "$line" >&2; exit 1;; esac
	done < "$1"
	PASS=$((PASS + 1))
}
assert_config_removed() {
	[ ! -f "$CONFIG" ] || { printf 'Configuration survived full removal\n' >&2; exit 1; }
	PASS=$((PASS + 1))
}
reset() {
	"$NODE_BIN" "$FS_HELPER" rm "$JOB" "$SAVED" "$MANUAL"
	mkdir -p "$JOB" "$SAVED"
	printf 'saved schedule\n' > "$CONFIG"
	: > "$ACTIONS"
	APK_PRESENT=0 OPKG_PRESENT=0 REMOVE_FAIL=0 SERVICE_FAIL=0 STOCK_FAIL=0 SPAWN_FAIL=0 DELAY_RESTORE=0
}

reset
printf '0.1.1\n' > "$MANUAL"
perform_removal
assert_contains "$JOB/result.json" '"state":"done"'
assert_contains "$JOB/result.json" '"method":"manual"'
assert_contains "$ACTIONS" 'service stop'
assert_contains "$ACTIONS" 'stock-led start'
assert_contains "$ACTIONS" 'service disable'
assert_contains "$ACTIONS" '/usr/libexec/led-control-remove'
assert_absent "$ACTIONS" 'apk del'
assert_absent "$ACTIONS" 'opkg remove'
assert_config_removed

reset; APK_PRESENT=1
perform_removal
assert_contains "$JOB/result.json" '"method":"apk"'
assert_contains "$ACTIONS" 'apk del luci-app-led-control'
assert_absent "$ACTIONS" 'opkg remove'
assert_config_removed

reset; OPKG_PRESENT=1
perform_removal
assert_contains "$JOB/result.json" '"method":"opkg"'
assert_contains "$ACTIONS" 'opkg remove luci-app-led-control'
assert_config_removed

reset; APK_PRESENT=1; mkdir -p "$SAVED/internet"
if perform_removal; then printf 'Deleted despite unrestored snapshot\n' >&2; exit 1; fi
assert_contains "$JOB/result.json" '"state":"error"'
assert_absent "$ACTIONS" 'apk del'
assert_absent "$ACTIONS" 'service disable'
assert_absent "$ACTIONS" 'stock-led start'

reset; APK_PRESENT=1 STOCK_FAIL=1
if perform_removal; then printf 'Deleted despite stock LED failure\n' >&2; exit 1; fi
assert_contains "$JOB/result.json" '"state":"error"'
assert_absent "$ACTIONS" 'apk del'

reset; APK_PRESENT=1 DELAY_RESTORE=1; mkdir -p "$SAVED/internet"
perform_removal
assert_contains "$JOB/result.json" '"state":"done"'
assert_contains "$ACTIONS" 'stock-led start'

reset; APK_PRESENT=1 SERVICE_FAIL=1
if perform_removal; then exit 1; fi
assert_absent "$ACTIONS" 'apk del'

reset; APK_PRESENT=1 REMOVE_FAIL=1
if perform_removal; then exit 1; fi
assert_contains "$JOB/result.json" '"state":"error"'
assert_contains "$CONFIG" 'saved schedule'

reset
if perform_removal; then exit 1; fi
assert_contains "$JOB/result.json" 'Installation method is unknown'
assert_absent "$ACTIONS" 'service stop'

reset
request_remove > "$LED_CONTROL_TEST_ROOT/reply"
assert_contains "$LED_CONTROL_TEST_ROOT/reply" '"accepted":true'
assert_contains "$ACTIONS" 'worker -S -b -x /usr/libexec/led-control-remove -- worker'
request_remove > "$LED_CONTROL_TEST_ROOT/reply"
assert_contains "$LED_CONTROL_TEST_ROOT/reply" '"accepted":false'

reset; SPAWN_FAIL=1
request_remove > "$LED_CONTROL_TEST_ROOT/reply"
assert_contains "$LED_CONTROL_TEST_ROOT/reply" '"accepted":false'
assert_contains "$JOB/result.json" '"state":"error"'
[ ! -d "$JOB/lock" ] || exit 1
printf 'PASS: %s removal assertions (manual, APK, IPK, restore failure, manager failure, queue)\n' "$PASS"
