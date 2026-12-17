#!/bin/sh
# Interactive hardware acceptance test. Only run on the intended WR3000U.
set -eu
CHECK_VERSION=0.2.0
CHECK_ARCHIVE=/tmp/luci-app-led-control-0.2.0-install.tar.gz
CHECK_SOURCE=/tmp/luci-app-led-control-0.2.0
CHECK_BACKUP=/tmp/led-control-before-test-$(date +%Y%m%d-%H%M%S)
CHECK_ACTIVE=0

fail() { printf '\nTEST FAILED: %s\n' "$*" >&2; exit 1; }
cleanup() {
	CHECK_CODE=$?
	trap - EXIT HUP INT TERM
	if [ "$CHECK_CODE" != 0 ] && [ "$CHECK_ACTIVE" = 1 ] && [ -f /etc/config/led-control ]; then
		printf '\nReturning LEDs to daytime after interrupted/failed test...\n'
		uci set led-control.main.enabled=0
		uci commit led-control
		/etc/init.d/led-control stop || true
		/etc/init.d/led start || true
	fi
	exit "$CHECK_CODE"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM

printf '\nChecking router identity...\n'
CHECK_BOARD_JSON=$(ubus call system board)
printf '%s\n' "$CHECK_BOARD_JSON"
CHECK_BOARD=$(printf '%s\n' "$CHECK_BOARD_JSON" | jsonfilter -e '@.board_name')
case "$CHECK_BOARD" in cudy,wr3000u*) ;; *) fail "Expected Cudy WR3000U, got: $CHECK_BOARD";; esac
date
for CHECK_COMMAND in jsonfilter start-stop-daemon cmp; do command -v "$CHECK_COMMAND" >/dev/null || fail "Missing $CHECK_COMMAND"; done
[ -r /usr/share/libubox/jshn.sh ] || fail 'Missing jshn; nothing installed.'
ubus -S list file | grep -q '^file$' || fail 'Missing rpcd-mod-file; nothing installed.'
[ -r "$CHECK_ARCHIVE" ] || fail 'Missing installation archive.'

umask 077
mkdir -p "$CHECK_BACKUP"
cp /etc/config/system "$CHECK_BACKUP/system"
crontab -l > "$CHECK_BACKUP/crontab" 2>/dev/null || true
if [ -f /etc/config/led-control ]; then cp /etc/config/led-control "$CHECK_BACKUP/led-control"; fi
printf 'Backup saved: %s\n' "$CHECK_BACKUP"

# A previous failed test may have left a constant power LED off. Recover its
# original state from the earliest hardware-test backup before taking a baseline.
if [ -x /etc/init.d/led-control ]; then /etc/init.d/led-control stop || true; fi
for CHECK_OLD in /tmp/led-control-before-test-*; do
	[ -f "$CHECK_OLD/leds" ] || continue
	while IFS='|' read -r CHECK_ID CHECK_ORIGINAL_TRIGGER CHECK_ORIGINAL_BRIGHTNESS; do
		case "$CHECK_ID" in ''|.|..|*[!a-zA-Z0-9_:.-]*) continue;; esac
		case "$CHECK_ORIGINAL_BRIGHTNESS" in ''|*[!0-9]*) continue;; esac
		[ -w "/sys/class/leds/$CHECK_ID/trigger" ] || continue
		case "$CHECK_ORIGINAL_TRIGGER" in
			none|default-on|phy[0-9]*rx|phy[0-9]*tx|phy[0-9]*assoc|phy[0-9]*radio|phy[0-9]*tpt)
				echo none > "/sys/class/leds/$CHECK_ID/trigger"
				echo "$CHECK_ORIGINAL_BRIGHTNESS" > "/sys/class/leds/$CHECK_ID/brightness"
				echo "$CHECK_ORIGINAL_TRIGGER" > "/sys/class/leds/$CHECK_ID/trigger"
				;;
		esac
	done < "$CHECK_OLD/leds"
	/etc/init.d/led start
	printf 'Recovered original constant/radio LEDs from %s\n' "$CHECK_OLD"
	break
done

trigger_of() {
	IFS= read -r CHECK_TRIGGER < "/sys/class/leds/$1/trigger"
	CHECK_TRIGGER=${CHECK_TRIGGER#*\[}
	CHECK_TRIGGER=${CHECK_TRIGGER%%\]*}
}
for CHECK_LED in /sys/class/leds/*; do
	CHECK_ID=${CHECK_LED##*/}
	trigger_of "$CHECK_ID"
	IFS= read -r CHECK_BRIGHTNESS < "$CHECK_LED/brightness"
	printf '%s|%s|%s\n' "$CHECK_ID" "$CHECK_TRIGGER" "$CHECK_BRIGHTNESS"
done > "$CHECK_BACKUP/leds"

install_package() {
	printf '\nInstalling led-control %s...\n' "$CHECK_VERSION"
	tar -xzf "$CHECK_ARCHIVE" -C /tmp
	sh "$CHECK_SOURCE/install.sh"
	CHECK_ACTIVE=1
	uci set led-control.main.debug=1
	uci commit led-control
	/etc/init.d/led-control restart
	sleep 2
	ubus -S list led-control | grep -q '^led-control$' || fail 'LED RPC endpoint did not load.'
}
wait_mode() {
	CHECK_EXPECTED=$1
	CHECK_ATTEMPT=0
	while [ "$CHECK_ATTEMPT" -lt 25 ]; do
		CHECK_STATUS=$(ubus call led-control status 2>/dev/null || true)
		CHECK_ACTUAL=$(printf '%s\n' "$CHECK_STATUS" | jsonfilter -e '@.mode' 2>/dev/null || true)
		CHECK_RUNNING=$(printf '%s\n' "$CHECK_STATUS" | jsonfilter -e '@.running' 2>/dev/null || true)
		if [ "$CHECK_ACTUAL" = "$CHECK_EXPECTED" ] && [ "$CHECK_RUNNING" = true ]; then
			printf 'PASS: mode=%s, daemon running\n' "$CHECK_EXPECTED"
			return 0
		fi
		sleep 1
		CHECK_ATTEMPT=$((CHECK_ATTEMPT + 1))
	done
	printf '%s\n' "$CHECK_STATUS"
	logread -e led-control || true
	printf '\nRuntime snapshot details:\n'
	find /var/run/led-control -maxdepth 3 -type f -print || true
	ubus call service list '{"name":"led-control"}' || true
	if [ -f /var/run/led-control/trace ]; then
		printf '\nDaemon trace (last 250 lines):\n'
		tail -n 250 /var/run/led-control/trace
	fi
	fail "Mode did not become $CHECK_EXPECTED"
}
set_mode() {
	uci set led-control.main.enabled=1
	uci set led-control.main.mode="$1"
	uci set led-control.main.start=22:00
	uci set led-control.main.end=08:00
	uci set led-control.main.night_mode=steady
	uci set led-control.main.steady_led=blue:wan-online
	uci -q delete led-control.main.leds || true
	uci commit led-control
	wait_mode "$1"
}
observe() {
	printf '\n%s\n' "$1"
	while :; do
		printf 'Press Enter if correct. Type n and Enter to stop.\n'
		IFS= read -r CHECK_REPLY
		case "$CHECK_REPLY" in
			''|y|Y) return 0;;
			n|N) fail 'Visual check was not confirmed.';;
			*) printf 'Input not recognized; press Enter to confirm or n to stop.\n';;
		esac
	done
}
verify_night() {
	CHECK_NIGHT=$1
	for CHECK_LED in /sys/class/leds/*; do
		CHECK_ID=${CHECK_LED##*/}
		case "$CHECK_ID" in mt76-phy*) continue;; esac
		trigger_of "$CHECK_ID"
		[ "$CHECK_TRIGGER" = none ] || fail "Unexpected trigger on $CHECK_ID: $CHECK_TRIGGER"
		IFS= read -r CHECK_BRIGHTNESS < "$CHECK_LED/brightness"
		CHECK_TARGET=0
		if [ "$CHECK_NIGHT" = steady ] && [ "$CHECK_ID" = blue:wan-online ]; then IFS= read -r CHECK_TARGET < "$CHECK_LED/max_brightness"; fi
		[ "$CHECK_BRIGHTNESS" = "$CHECK_TARGET" ] || fail "Unexpected brightness on $CHECK_ID"
	done
	printf 'PASS: all physical LED triggers and brightness match %s\n' "$CHECK_NIGHT"
}
verify_restored() {
	while IFS='|' read -r CHECK_ID CHECK_ORIGINAL_TRIGGER CHECK_ORIGINAL_BRIGHTNESS; do
		trigger_of "$CHECK_ID"
		[ "$CHECK_TRIGGER" = "$CHECK_ORIGINAL_TRIGGER" ] || fail "Trigger not restored for $CHECK_ID: $CHECK_TRIGGER != $CHECK_ORIGINAL_TRIGGER"
		if [ "$CHECK_ORIGINAL_TRIGGER" = none ]; then
			IFS= read -r CHECK_BRIGHTNESS < "/sys/class/leds/$CHECK_ID/brightness"
			[ "$CHECK_BRIGHTNESS" = "$CHECK_ORIGINAL_BRIGHTNESS" ] || fail "Constant LED brightness not restored for $CHECK_ID"
		fi
	done < "$CHECK_BACKUP/leds"
	cmp -s /etc/config/system "$CHECK_BACKUP/system" || fail '/etc/config/system was changed.'
	crontab -l > "$CHECK_BACKUP/crontab-after" 2>/dev/null || true
	cmp -s "$CHECK_BACKUP/crontab" "$CHECK_BACKUP/crontab-after" || fail 'Crontab was changed.'
	printf 'PASS: original triggers restored; stock configuration and crontab unchanged\n'
}

install_package
set_mode day
set_mode off
verify_night off
observe 'TEST 1: all physical LEDs should be OFF. Network should still work.'
set_mode steady
verify_night steady
observe 'TEST 2: only blue Internet should be ON steadily, no blinking.'
printf '\nTesting LED-Control brightness presets on this binary-LED router...\n'
uci set led-control.main.brightness=0
set_mode brightness
verify_night off
uci set led-control.main.brightness=100
uci commit led-control
sleep 12
for CHECK_LED in /sys/class/leds/*; do
	CHECK_ID=${CHECK_LED##*/}
	case "$CHECK_ID" in mt76-phy*) continue;; esac
	trigger_of "$CHECK_ID"
	[ "$CHECK_TRIGGER" = none ] || fail "Brightness mode did not stop blinking for $CHECK_ID"
	IFS= read -r CHECK_BRIGHTNESS < "$CHECK_LED/brightness"
	IFS= read -r CHECK_TARGET < "$CHECK_LED/max_brightness"
	[ "$CHECK_BRIGHTNESS" = "$CHECK_TARGET" ] || fail "Full brightness failed for $CHECK_ID"
done
printf 'PASS: brightness presets 0 and 100; no unsupported intermediate levels used\n'
set_mode day
verify_restored
observe 'TEST 3: normal daytime LEDs, including Wi-Fi/traffic blinking, should be back.'

printf '\nTesting schedule using current router time (system clock is not changed)...\n'
CHECK_HOUR=$(date +%H); CHECK_MINUTE=$(date +%M)
CHECK_HOUR=${CHECK_HOUR#0}; CHECK_MINUTE=${CHECK_MINUTE#0}
CHECK_NOW=$(( ${CHECK_HOUR:-0} * 60 + ${CHECK_MINUTE:-0} ))
clock_value() { printf '%02d:%02d' "$(( $1 / 60 ))" "$(( $1 % 60 ))"; }
uci set led-control.main.mode=auto
uci set led-control.main.start="$(clock_value "$CHECK_NOW")"
uci set led-control.main.end="$(clock_value "$(( (CHECK_NOW + 60) % 1440 ))")"
uci commit led-control
wait_mode steady
verify_night steady
uci set led-control.main.start="$(clock_value "$(( (CHECK_NOW + 120) % 1440 ))")"
uci set led-control.main.end="$(clock_value "$(( (CHECK_NOW + 180) % 1440 ))")"
uci commit led-control
wait_mode day
verify_restored

printf '\nTesting removal from NIGHT mode via the same RPC used by LuCI...\n'
set_mode off
CHECK_REMOVE=$(ubus call led-control remove)
printf '%s\n' "$CHECK_REMOVE"
[ "$(printf '%s\n' "$CHECK_REMOVE" | jsonfilter -e '@.accepted')" = true ] || fail 'Removal request was rejected.'
CHECK_ATTEMPT=0
while [ "$CHECK_ATTEMPT" -lt 50 ]; do
	CHECK_RESULT=$(cat /var/run/led-control-removal/result.json 2>/dev/null || true)
	CHECK_STATE=$(printf '%s\n' "$CHECK_RESULT" | jsonfilter -e '@.state' 2>/dev/null || true)
	case "$CHECK_STATE" in done) break;; error) printf '%s\n' "$CHECK_RESULT"; cat /var/run/led-control-removal/remove.log; fail 'Removal failed.';; esac
	sleep 1
	CHECK_ATTEMPT=$((CHECK_ATTEMPT + 1))
done
[ "$CHECK_STATE" = done ] || fail 'Removal timed out.'
CHECK_ACTIVE=0
printf '%s\n' "$CHECK_RESULT"
[ ! -e /usr/libexec/led-control ] || fail 'Backend remained after removal.'
[ ! -e /www/luci-static/resources/view/led-control/settings.js ] || fail 'LuCI view remained after removal.'
[ ! -e /etc/init.d/led-control ] || fail 'Service remained after removal.'
[ ! -e /etc/config/led-control ] || fail 'Settings survived full removal.'
verify_restored
observe 'TEST 4: package is removed. Original daytime LEDs should work again.'

printf '\nReinstalling for normal use...\n'
install_package
uci set led-control.main.enabled=1
uci set led-control.main.mode=auto
uci set led-control.main.start=22:00
uci set led-control.main.end=08:00
uci set led-control.main.night_mode=steady
uci set led-control.main.steady_led=blue:wan-online
uci -q delete led-control.main.debug || true
uci commit led-control
/etc/init.d/led-control restart
sleep 12
ubus call led-control status
uci show led-control
printf '\nROUTER_TESTS_OK: installed %s; auto 22:00-08:00, one steady Internet LED.\n' "$CHECK_VERSION"
printf 'LuCI: http://192.168.1.1/cgi-bin/luci/admin/system/led-control\n'
printf 'Backup: %s\n' "$CHECK_BACKUP"
