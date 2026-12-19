#!/system/bin/sh
MODDIR=${0%/*}
if [ -f "$MODDIR/.daemon.lock" ]; then
  PID=$(cat "$MODDIR/.daemon.lock" 2>/dev/null)
  [ -n "$PID" ] && kill "$PID" 2>/dev/null
fi
# Reboot after uninstall restores stock charging control fully.
