#!/system/bin/sh
# MIX Flip (ruyi) 67W full-charge daemon for KernelSU, v1.4.
# v1.4 (user request): all battery-temperature tiers removed. While charging
# the daemon always pauses the vendor thermal daemon, clears every charge
# cooling vote it can reach, and forces every writable charge ceiling to max.
# The kernel JEITA step-charge voter and CV voltage taper may still cap the
# effective current (constant_charge_current readback); the periodic ccc
# probe logs whether a direct write sticks or the kernel voter overrides it.
# WARNING: no temperature protection from this module anymore. An optional
# hard cutoff can be re-enabled via SAFETY_CUTOFF_TEMP in config.conf.

MODDIR=${0%/*}
LOG="$MODDIR/charge.log"
LOCK="$MODDIR/.daemon.lock"

CAPACITY_STOP_FORCE=85
FULL_FCC_UA=15000000
FULL_INPUT_UA=6000000
# Optional hard safety cutoff in 0.1C (e.g. 550 = 55.0C): above it the daemon
# hands control back to stock thermal. 0 = disabled (v1.4 default per user).
SAFETY_CUTOFF_TEMP=0
# Periodically probe whether writing constant_charge_current sticks.
CCC_PROBE=1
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
/sys/class/power_supply/battery/charge_current_limit
/sys/class/power_supply/main/constant_charge_current_max
/sys/class/power_supply/main/constant_charge_current
/sys/class/power_supply/charge-pump/constant_charge_current_max
/sys/class/power_supply/cp-charge-pump/constant_charge_current_max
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
  # v1.4: clear every charge-related cooling device, not just "battery"
  for d in /sys/class/thermal/cooling_device*; do
    _t=$(cat "$d/type" 2>/dev/null)
    case "$_t" in
      *batt*|*charg*|*usb*|*cp*|*pump*) write_node "$d/cur_state" 0 ;;
    esac
  done
}

# Probe: write FULL_FCC_UA straight into constant_charge_current, wait a
# second, read back. If the readback stays at the written value the write
# sticks; if it falls back to a lower value the kernel JEITA/step-charge
# voter is overriding us and only a kernel change could remove that cap.
CCC_PROBE_RESULT=""
ccc_probe() {
  [ "$CCC_PROBE" = "1" ] || return 0
  _node=/sys/class/power_supply/battery/constant_charge_current
  [ -f "$_node" ] || return 0
  _before=$(read_node "$_node")
  echo "$FULL_FCC_UA" > "$_node" 2>/dev/null
  sleep 1
  _after=$(read_node "$_node")
  case "$_after" in ''|*[!0-9]*) _after=0 ;; esac
  if [ "$_after" -ge $((FULL_FCC_UA * 9 / 10)) ]; then
    CCC_PROBE_RESULT="stuck"
  else
    CCC_PROBE_RESULT="overwritten"
  fi
  log "ccc probe: before=${_before} wrote=${FULL_FCC_UA} readback=${_after} -> $CCC_PROBE_RESULT"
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
  log "snap state=$1 temp=${TEMP} cap=${CAP}% batt=${CUR}uA/${VOL}uV usb=${USBI}uA/${USBV}uV icl=${ICL} ccc=${CCC} ccl=${CCL} batt_cdev=${CDEV_CUR} probe=${CCC_PROBE_RESULT:-}"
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
  printf '{"ts":%s,"state":"%s","status":"%s","temp":%s,"cap":%s,"batt_v_uv":%s,"batt_i_ua":%s,"usb_v_uv":%s,"usb_i_ua":%s,"usb_online":%s,"charge_type":"%s","usb_type":"%s","ccc_ua":%s,"ccl":%s,"icl_ua":%s,"thermald_paused":%s,"ccc_probe":"%s","fcc_target_ua":%s}\n' \
    "$(date +%s)" "$1" "${STATUS:-}" "${TEMP:-0}" "${CAP:-0}" "${_bv:-0}" "${_bi:-0}" "${_uv:-0}" "${_ui:-0}" "${_online:-0}" "$_ct" "$_ut" "${_ccc:-0}" "${_ccl:-0}" "${_icl:-0}" "$_paused" "${CCC_PROBE_RESULT:-}" "$FULL_FCC_UA" \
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
    echo "== all cooling devices =="
    for d in /sys/class/thermal/cooling_device*; do
      echo "$d type=$(cat "$d/type" 2>/dev/null) cur=$(read_node "$d/cur_state") max=$(read_node "$d/max_state")"
    done
    echo "== power_supply entries =="
    for d in /sys/class/power_supply/*; do
      echo "[$d] $(ls "$d" 2>/dev/null | tr '\n' ' ')"
    done
    echo "== debugfs charger/voter candidates =="
    ls /sys/kernel/debug/qcom-battery /sys/kernel/debug/battery /sys/kernel/debug/charger /sys/kernel/debug/pmic-voter /sys/kernel/debug/voter 2>/dev/null
    find /sys/kernel/debug -maxdepth 2 \( -iname '*voter*' -o -iname '*jeita*' -o -iname '*step*chg*' -o -iname '*fcc*' \) 2>/dev/null | head -40
    find /sys/class/power_supply -maxdepth 2 \( -iname '*jeita*' -o -iname '*step*' -o -iname '*voter*' \) 2>/dev/null | head -40
  } >> "$LOG" 2>/dev/null
}

while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done
sleep 5
log "daemon v1.4 started pid=$$ mode=no-temp-tiers fcc_target=${FULL_FCC_UA} safety_cutoff=${SAFETY_CUTOFF_TEMP} stop_thermald=$STOP_THERMALD_WHILE_FULL"
dump_diag_once

STATE="idle"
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

  # Optional hard safety cutoff (disabled by default in v1.4)
  if [ "$SAFETY_CUTOFF_TEMP" -gt 0 ] 2>/dev/null && [ "$TEMP" -ge "$SAFETY_CUTOFF_TEMP" ]; then
    if [ "$STATE" != "cutoff" ]; then
      thermald_resume
      log "SAFETY CUTOFF: temp $((TEMP / 10)).$((TEMP % 10))C >= $((SAFETY_CUTOFF_TEMP / 10)).$((SAFETY_CUTOFF_TEMP % 10))C, stock thermal restored"
      STATE="cutoff"
      snapshot "$STATE"
    fi
    write_status "cutoff"
    sleep 2
    continue
  fi

  # v1.4: no temperature tiers. Always full ceilings while charging.
  thermald_pause
  clear_thermal_throttle
  apply_limits "$FULL_FCC_UA" "$FULL_INPUT_UA"
  NEW_STATE="full"

  if [ "$NEW_STATE" != "$STATE" ]; then
    STATE="$NEW_STATE"
    snapshot "$STATE"
  fi

  # Periodic snapshot + ccc probe every ~30s while charging
  TICK=$((TICK + 1))
  if [ "$TICK" -ge 30 ]; then
    TICK=0
    ccc_probe
    snapshot "$STATE"
  fi

  write_status "$STATE"
  sleep "$POLL_SECONDS"
done
