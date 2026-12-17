#!/bin/sh
set -eu
BACKEND=$1
NODE_BIN=$2
FS_HELPER=$3
LED_CONTROL_LIBRARY=1
export LED_CONTROL_LIBRARY
LED_CONTROL_LED_ROOT="$LED_CONTROL_TEST_ROOT/leds"
LED_CONTROL_RUN="$LED_CONTROL_TEST_ROOT/run"
export LED_CONTROL_LED_ROOT LED_CONTROL_RUN
"$NODE_BIN" "$FS_HELPER" init
. "$BACKEND"

mkdir() { "$NODE_BIN" "$FS_HELPER" mkdir "$@"; }
rm() { "$NODE_BIN" "$FS_HELPER" rm "$@"; }
mv() { "$NODE_BIN" "$FS_HELPER" mv "$@"; }
normalize() { "$NODE_BIN" "$FS_HELPER" normalize; }
date() { printf '%s\n' "$CLOCK"; }
config_load() { return 0; }
config_get() { eval "$1=\${C_$3-\${4-}}"; }
config_get_bool() { config_get "$@"; }
config_list_foreach() { for entry in ${C_leds-}; do "$3" "$entry"; done; }

C_enabled=1 C_mode=auto C_start=22:00 C_end=08:00 C_night_mode=steady C_steady_led=internet C_leds=
CLOCK=12:00
PASS=0
assert_eq() {
	if [ "$1" != "$2" ]; then printf 'FAIL: %s: got <%s>, expected <%s>\n' "$3" "$1" "$2" >&2; exit 1; fi
	PASS=$((PASS + 1))
}
assert_file() { read_value "$1"; assert_eq "$VALUE" "$2" "$3"; }
check_time() { CLOCK=$1; load_settings; effective_mode; assert_eq "$EFFECTIVE" "$2" "schedule $CLOCK"; }

check_time 21:59 day
check_time 22:00 steady
check_time 23:59 steady
check_time 00:00 steady
check_time 07:59 steady
check_time 08:00 day
C_start=08:30 C_end=17:15
check_time 08:29 day
check_time 08:30 steady
check_time 17:14 steady
check_time 17:15 day
C_start=22:00 C_end=08:00
for invalid in 24:00 12:60 7:00 '22:00;echo x' ''; do
	if time_minutes "$invalid"; then printf 'Invalid time accepted\n' >&2; exit 1; fi
	PASS=$((PASS + 1))
done
C_end=22:00
if load_settings; then printf 'Equal endpoints accepted\n' >&2; exit 1; fi
PASS=$((PASS + 1)); C_end=08:00

CLOCK=12:00; tick
assert_file "$LED_ROOT/power/brightness" 1 'day leaves power alone'
assert_file "$LED_ROOT/internet/trigger" 'none timer heartbeat default-on [netdev] phy0tpt' 'day leaves trigger alone'
CLOCK=22:00; tick; normalize
assert_file "$LED_ROOT/power/brightness" 0 'night power off'
assert_file "$LED_ROOT/wifi/brightness" 0 'night wifi LED off'
assert_file "$LED_ROOT/internet/brightness" 1 'night internet steady on'
assert_file "$LED_ROOT/internet/trigger" '[none]' 'steady has no traffic trigger'
assert_file "$LED_ROOT/mt76-phy0/trigger" 'none timer heartbeat default-on netdev [phy0tpt]' 'internal radio LED excluded'
tick; normalize
assert_file "$RUN/saved/internet/trigger" netdev 'repeated night tick preserves original snapshot'

C_mode=off; tick; normalize
assert_file "$LED_ROOT/internet/brightness" 0 'manual blackout'
C_mode=steady; tick; normalize
assert_file "$LED_ROOT/internet/brightness" 1 'manual steady'
C_mode=day; tick; normalize
assert_file "$LED_ROOT/power/brightness" 1 'restore power'
assert_file "$LED_ROOT/internet/brightness" 0 'restore initial brightness'
assert_file "$LED_ROOT/internet/trigger" '[netdev]' 'restore netdev'
assert_file "$LED_ROOT/internet/device_name" wan 'restore device'
assert_file "$LED_ROOT/internet/link" 1 'restore link'
assert_file "$LED_ROOT/internet/tx" 0 'restore traffic flag'
assert_file "$LED_ROOT/wifi/trigger" '[phy0tpt]' 'restore radio trigger'
[ ! -d "$RUN/saved/power" ] || exit 1

C_mode=off; tick; normalize
C_leds=internet; tick; normalize
assert_file "$LED_ROOT/power/brightness" 1 'removed selection restored immediately'
assert_file "$LED_ROOT/wifi/trigger" '[phy0tpt]' 'removed radio selection restored'
C_enabled=0; tick; normalize
assert_file "$LED_ROOT/internet/trigger" '[netdev]' 'disabling restores daytime'
C_enabled=1 C_mode=steady C_leds=power
if tick; then printf 'Unmanaged steady LED accepted\n' >&2; exit 1; fi
assert_file "$RUN/mode" error 'invalid config reports error'
C_mode=off C_leds='../escape power'; tick; normalize
assert_file "$LED_ROOT/power/brightness" 0 'safe LED still handled'
[ ! -d "$RUN/escape" ] || exit 1
C_start=invalid
if tick; then exit 1; fi
normalize
assert_file "$LED_ROOT/power/brightness" 1 'invalid config restores originals'
C_start=22:00 C_mode=off C_leds=internet
printf '[mystery-trigger]\n' > "$LED_ROOT/internet/trigger"
if tick; then printf 'Unsupported trigger overwritten\n' >&2; exit 1; fi
assert_file "$LED_ROOT/internet/trigger" '[mystery-trigger]' 'unsupported trigger left untouched'

# Genuine multi-level LED versus binary LEDs, including mixed selections.
C_mode=brightness C_leds=dimmer C_brightness=25
tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 64 '25 percent on 8-bit dimmer'
C_brightness=50; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 128 '50 percent on 8-bit dimmer'
C_brightness=75; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 191 '75 percent on 8-bit dimmer'
C_brightness=100; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 255 'full dimmer brightness'
C_brightness=0; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 0 'brightness preset off'
C_mode=day; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 128 'dimmer restored to original brightness'
C_mode=brightness C_leds=power C_brightness=25
if tick; then printf 'Binary LED accepted dimming\n' >&2; exit 1; fi
assert_file "$LED_ROOT/power/brightness" 1 'unsupported dimming does not darken binary LED'
C_brightness=0; tick; normalize
assert_file "$LED_ROOT/power/brightness" 0 'binary LED supports off'
C_brightness=100; tick; normalize
assert_file "$LED_ROOT/power/brightness" 1 'binary LED supports on'
C_leds='power dimmer' C_brightness=50
if tick; then printf 'Mixed binary selection accepted intermediate brightness\n' >&2; exit 1; fi
assert_file "$LED_ROOT/dimmer/brightness" 128 'mixed selection fails before writing dimmer'
C_leds=dimmer C_brightness=50 C_mode=auto C_night_mode=brightness CLOCK=22:00
tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 128 'scheduled brightness at night'
CLOCK=08:00; tick; normalize
assert_file "$LED_ROOT/dimmer/brightness" 128 'scheduled brightness restores morning state'
C_brightness=101
if tick; then printf 'Invalid brightness accepted\n' >&2; exit 1; fi
PASS=$((PASS + 1))
printf 'PASS: %s backend assertions\n' "$PASS"
