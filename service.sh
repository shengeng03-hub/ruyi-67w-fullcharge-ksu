#!/system/bin/sh
# MIX Flip (ruyi) 67W full-charge daemon for KernelSU, v1.3.
# v1.0 log on the real device: battery cooling_device cur=14/16 and only
# 0.875A into the battery at 43.1C/56%, i.e. mi_thermald's vote wins between
# polls. v1.2 therefore pauses the vendor thermal daemon while charging below
# the temperature limit (kernel thermal zones for CPU/GPU stay active), clears
# its charge vote, and restarts it as soon as throttling should apply.

MODDIR=${0%/*}
LOG="$MODDIR/charge.log"
LOCK="$MODDIR/.daemon.lock"

TEMP_LIMIT=450
TEMP_RECOVER=438
CAPACITY_STOP_FORCE=85
FULL_FCC_UA=12200000
FULL_INPUT_UA=6000000
TIER1_FCC_UA=8000000
TIER1_INPUT_UA=4500000
TIER2_FCC_UA=5500000
TIER2_INPUT_UA=3000000
TIER3_FCC_UA=3000000
TIER3_INPUT_UA=2000000
TIER4_FCC_UA=1500000
TIER4_INPUT_UA=1000000
POLL_SECONDS=1
STOP_THERMALD_WHILE_FULL=1
[ -f "$MODDIR/config.conf" ] && . "$MODDIR/config.conf"

if [ -f "$LOCK" ]; then
  OLD_PID=$(cat "$LOCK" 2>/dev/null)
  [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null && exit 0
fi
echo $$ > "$LOCK"

log() {
  echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"
  LINES=$(wc -l < "$LOG" 2>/dev/null || echo 0)
  if [ "$LINES" -gt 600 ]; then
    tail -n 300 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
  fi
}

read_node() { [ -f "$1" ] && cat "$1" 2>/dev/null; }

# Track nodes whose write failed so we log each failure only once
FAILED_NODES=" "
write_node() {
  [ -f "$1" ] || return 0
  if ! echo "$2" > "$1" 2>/dev/null; then
    case "$FAILED_NODES" in
      *" $1 "*) ;;
      *) FAILED_NODES="$FAILED_NODES$1 "; log "write FAILED: $1 <- $2" ;;
    esac
  fi
}

FCC_NODES="
/sys/class/power_supply/battery/constant_charge_current_max
/sys/class/power_supply/battery/constant_charge_current
/sys/class/power_supply/battery/current_max
/sys/class/power_supply/battery/fast_charge_current
/sys/class/power_supply/bms/constant_charge_current_max
/sys/class/power_supply/bms/fastchg_current_limit
/sys/class/qcom-battery/constant_charge_current_max
/sys/class/qcom-battery/constant_charge_current
"
INPUT_NODES="
/sys/class/power_supply/battery/input_current_limit
/sys/class/power_supply/usb/input_current_limit
/sys/class/power_supply/usb/current_max
/sys/class/power_supply/main/input_current_limit
/sys/class/qcom-battery/input_current_limit
"
THERMAL_NODES="
/sys/class/power_supply/battery/charge_control_limit
/sys/class/power_supply/battery/system_temp_level
/sys/class/qcom-battery/charge_control_limit
/sys/class/qcom-battery/system_temp_level
"

apply_limits() {
  for n in $FCC_NODES; do write_node "$n" "$1"; done
  for n in $INPUT_NODES; do write_node "$n" "$2"; done
}

battery_cooling_device() {
  for d in /sys/class/thermal/cooling_device*; do
    [ "$(cat "$d/type" 2>/dev/null)" = "battery" ] && echo "$d" && return 0
  done
}
BATT_CDEV=$(battery_cooling_device)

clear_thermal_throttle() {
  for n in $THERMAL_NODES; do write_node "$n" 0; done
  [ -n "$BATT_CDEV" ] && write_node "$BATT_CDEV/cur_state" 0
}

# Vendor thermal daemon handling
THERMALD_SERVICES="mi_thermald thermal-engine thermald vendor.thermal-engine mi-thermald thermal_manager"
STOPPED_SERVICES=""
thermald_pause() {
  [ "$STOP_THERMALD_WHILE_FULL" = "1" ] || return 0
  [ -n "$STOPPED_SERVICES" ] && return 0
  for s in $THERMALD_SERVICES; do
    if [ "$(getprop init.svc.$s)" = "running" ]; then
      stop "$s" 2>/dev/null
      STOPPED_SERVICES="$STOPPED_SERVICES $s"
      log "paused thermal service: $s"
    fi
  done
}
thermald_resume() {
  [ -n "$STOPPED_SERVICES" ] || return 0
  for s in $STOPPED_SERVICES; do
    start "$s" 2>/dev/null
    log "resumed thermal service: $s"
  done
  STOPPED_SERVICES=""
}

snapshot() {
  TEMP=$(read_node /sys/class/power_supply/battery/temp)
  CUR=$(read_node /sys/class/power_supply/battery/current_now)
  VOL=$(read_node /sys/class/power_supply/battery/voltage_now)
  CAP=$(read_node /sys/class/power_supply/battery/capacity)
  CCL=$(read_node /sys/class/power_supply/battery/charge_control_limit)
  CCC=$(read_node /sys/class/power_supply/battery/constant_charge_current)
  USBV=$(read_node /sys/class/power_supply/usb/voltage_now)
  USBI=$(read_node /sys/class/power_supply/usb/current_now)
  ICL=$(read_node /sys/class/power_supply/usb/input_current_limit)
  CDEV_CUR=""
  [ -n "$BATT_CDEV" ] && CDEV_CUR=$(read_node "$BATT_CDEV/cur_state")
  log "snap state=$1 temp=${TEMP} cap=${CAP}% batt=${CUR}uA/${VOL}uV usb=${USBI}uA/${USBV}uV icl=${ICL} ccc=${CCC} ccl=${CCL} batt_cdev=${CDEV_CUR}"
}


# Status file for the WebUI (webroot/index.html), refreshed every poll
write_status() {
  _bv=$(read_node /sys/class/power_supply/battery/voltage_now)
  _bi=$(read_node /sys/class/power_supply/battery/current_now)
  _uv=$(read_node /sys/class/power_supply/usb/voltage_now)
  _ui=$(read_node /sys/class/power_supply/usb/current_now)
  _ct=$(read_node /sys/class/power_supply/battery/charge_type)
  _ut=$(read_node /sys/class/power_supply/usb/usb_type)
  _ccc=$(read_node /sys/class/power_supply/battery/constant_charge_current)
  _ccl=$(read_node /sys/class/power_supply/battery/charge_control_limit)
  _icl=$(read_node /sys/class/power_supply/usb/input_current_limit)
  _online=$(read_node /sys/class/power_supply/usb/online)
  _paused=0; [ -n "$STOPPED_SERVICES" ] && _paused=1
  printf '{"ts":%s,"state":"%s","status":"%s","temp":%s,"cap":%s,"batt_v_uv":%s,"batt_i_ua":%s,"usb_v_uv":%s,"usb_i_ua":%s,"usb_online":%s,"charge_type":"%s","usb_type":"%s","ccc_ua":%s,"ccl":%s,"icl_ua":%s,"thermald_paused":%s}\n' \
    "$(date +%s)" "$1" "${STATUS:-}" "${TEMP:-0}" "${CAP:-0}" "${_bv:-0}" "${_bi:-0}" "${_uv:-0}" "${_ui:-0}" "${_online:-0}" "$_ct" "$_ut" "${_ccc:-0}" "${_ccl:-0}" "${_icl:-0}" "$_paused" \
    > "$MODDIR/status.json.tmp" 2>/dev/null && mv "$MODDIR/status.json.tmp" "$MODDIR/status.json" 2>/dev/null
}

dump_diag_once() {
  {
    echo "== thermal services =="
    for s in $THERMALD_SERVICES; do echo "$s: $(getprop init.svc.$s)"; done
    echo "== thermal config files =="
    ls /vendor/etc/thermal* /odm/etc/thermal* /vendor/etc/*therm* 2>/dev/null
    ls /data/vendor/thermal/ 2>/dev/null
    echo "== charge nodes values =="
    for n in $FCC_NODES $INPUT_NODES $THERMAL_NODES \
      /sys/class/power_supply/battery/charge_control_limit_max \
      /sys/class/power_supply/battery/charge_type \
      /sys/class/power_supply/usb/online \
      /sys/class/power_supply/usb/usb_type; do
      [ -f "$n" ] && echo "$n = $(cat "$n" 2>/dev/null) writable=$([ -w "$n" ] && echo yes || echo no)"
    done
    echo "battery cooling device: $BATT_CDEV cur=$(read_node "$BATT_CDEV/cur_state") max=$(read_node "$BATT_CDEV/max_state")"
  } >> "$LOG" 2>/dev/null
}

while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 5
log "daemon v1.3 started pid=$$ temp_limit=$((TEMP_LIMIT / 10)).$((TEMP_LIMIT % 10))C stop_thermald=$STOP_THERMALD_WHILE_FULL"
dump_diag_once

STATE="idle"
THROTTLED=0
TICK=0

while true; do
  if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
    thermald_resume
    log "module disabled/removed, daemon exits"
    rm -f "$LOCK"
    exit 0
  fi

  STATUS=$(read_node /sys/class/power_supply/battery/status)
  TEMP=$(read_node /sys/class/power_supply/battery/temp)
  CAP=$(read_node /sys/class/power_supply/battery/capacity)
  case "$TEMP" in ''|*[!0-9-]*) TEMP="" ;; esac
  case "$CAP" in ''|*[!0-9]*) CAP=0 ;; esac

  if [ "$STATUS" != "Charging" ] || [ -z "$TEMP" ]; then
    if [ "$STATE" != "idle" ]; then
      thermald_resume
      log "not charging (status=$STATUS), stock control restored"
      STATE="idle"
      THROTTLED=0
    fi
    write_status "idle"
    sleep 2
    continue
  fi

  if [ "$CAP" -ge "$CAPACITY_STOP_FORCE" ]; then
    if [ "$STATE" != "taper" ]; then
      thermald_resume
      log "capacity ${CAP}% >= ${CAPACITY_STOP_FORCE}%, stock taper takes over"
      STATE="taper"
    fi
    write_status "taper"
    sleep 2
    continue
  fi

  if [ "$THROTTLED" = "1" ] && [ "$TEMP" -le "$TEMP_RECOVER" ]; then
    THROTTLED=0
    log "temp back to $((TEMP / 10)).$((TEMP % 10))C, full charge restored"
  fi
  [ "$TEMP" -ge "$TEMP_LIMIT" ] && THROTTLED=1

  if [ "$THROTTLED" = "0" ]; then
    thermald_pause
    clear_thermal_throttle
    apply_limits "$FULL_FCC_UA" "$FULL_INPUT_UA"
    NEW_STATE="full"
  else
    # Keep mi_thermald paused through tier1/tier2: resuming it at 45C made it
    # slam charge_control_limit back to 15/16 (seen in v1.1 log). Our own
    # tier limits do the reduction; hand back to stock only from 49C.
    if [ "$TEMP" -lt 490 ]; then thermald_pause; else thermald_resume; fi
    if [ "$TEMP" -lt 470 ]; then
      apply_limits "$TIER1_FCC_UA" "$TIER1_INPUT_UA"; NEW_STATE="tier1"
    elif [ "$TEMP" -lt 490 ]; then
      apply_limits "$TIER2_FCC_UA" "$TIER2_INPUT_UA"; NEW_STATE="tier2"
    elif [ "$TEMP" -lt 510 ]; then
      apply_limits "$TIER3_FCC_UA" "$TIER3_INPUT_UA"; NEW_STATE="tier3"
    else
      apply_limits "$TIER4_FCC_UA" "$TIER4_INPUT_UA"; NEW_STATE="tier4"
    fi
  fi

  if [ "$NEW_STATE" != "$STATE" ]; then
    STATE="$NEW_STATE"
    snapshot "$STATE"
  fi

  # Periodic snapshot every ~30s while charging, to verify real power
  TICK=$((TICK + 1))
  if [ "$TICK" -ge 30 ]; then
    TICK=0
    snapshot "$STATE"
  fi

  write_status "$STATE"
  sleep "$POLL_SECONDS"
done
