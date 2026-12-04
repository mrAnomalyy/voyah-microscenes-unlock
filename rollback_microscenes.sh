#!/usr/bin/env bash
# Restore a sceneengine.db backup and restart ScenarioService.
# Usage: ./rollback_microscenes.sh [-s SERIAL] [backup_file]
# Note: restoring an original DB (version 0.01) causes the engine to regenerate
# the stock skill list from built-ins on next startup.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SERIAL=""
BAK=""

while [ $# -gt 0 ]; do
  case "$1" in
    -s)
      if [ $# -lt 2 ]; then
        echo "ERROR: -s requires a device serial" >&2
        exit 1
      fi
      SERIAL="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [-s SERIAL] [backup_file]"
      exit 0
      ;;
    *)
      BAK="$1"
      shift
      ;;
  esac
done

if [ -z "$BAK" ]; then
  BAK="$(ls -t "$HERE"/backups/sceneengine.db.*.bak 2>/dev/null | head -n 1 || true)"
fi

if [ -z "$BAK" ] || [ ! -f "$BAK" ]; then
  echo "ERROR: Backup file not found. Pass a path explicitly or run unlock_microscenes.sh first." >&2
  exit 1
fi

ADB=(adb)
[ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")

PKG="com.voyah_invent.scenario"
DB="/data/user/0/$PKG/files/sceneengine.db"

if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
  ROOT() { "${ADB[@]}" shell "$1"; }
else
  ROOT() { "${ADB[@]}" shell "su 0,shell sh -p -c '$1'"; }
fi

ORIG_ENFORCE="$(ROOT 'getenforce' | tr -d '\r')"
restore_selinux() {
  if [ "$ORIG_ENFORCE" = "Enforcing" ]; then
    ROOT 'setenforce 1' >/dev/null 2>&1 || true
  fi
}
trap restore_selinux EXIT

echo "Restoring $BAK (SELinux: $ORIG_ENFORCE)"
"${ADB[@]}" push "$BAK" /data/local/tmp/se.db.push >/dev/null
ROOT "am force-stop $PKG; sleep 1; setenforce 0; cp /data/local/tmp/se.db.push $DB && rm -f $DB-wal $DB-shm $DB-journal && chown system:system $DB && chmod 600 $DB && chcon u:object_r:system_app_data_file:s0 $DB && rm -f /data/local/tmp/se.db.*" >/dev/null
restore_selinux
ROOT "am startservice $PKG/.service.ScenarioService" >/dev/null

echo "OK: Restored $BAK and restarted ScenarioService."
