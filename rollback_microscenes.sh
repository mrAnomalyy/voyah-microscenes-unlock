#!/usr/bin/env bash
# Restore a sceneengine.db backup and restart ScenarioService.
# Root access is acquired temporarily when needed and automatically disabled on exit.
# Usage: ./rollback_microscenes.sh [-s SERIAL] [backup_file]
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
POLICY_PATH="/mnt/vendor/persist/xdja_idps/data/update/policy/new_policy"
POLICY_BAK="/data/local/tmp/orig_idps_policy.bak"
TEMP_POLICY="$HERE/tools/temp_root_policy.tar.gz"
ROOT_OFF_CMD='printf "\x30" | dd of=/dev/__properties__/u:object_r:exported2_default_prop:s0 bs=1 seek=6896 count=1 conv=notrunc 2>/dev/null; printf "\x31" | dd of=/dev/__properties__/u:object_r:exported_secure_prop:s0 bs=1 seek=460 count=1 conv=notrunc 2>/dev/null; setprop service.adb.root 0; setprop ctl.restart adbd'

ROOT_MODE=""
WE_ENABLED_ROOT=""
ORIG_ENFORCE=""

ROOT() {
  if [ "$ROOT_MODE" = "native" ]; then
    "${ADB[@]}" shell "$1"
  else
    "${ADB[@]}" shell "su 0,shell sh -p -c '$1'"
  fi
}

cleanup() {
  if [ "$ORIG_ENFORCE" = "Enforcing" ] && [ -n "$ROOT_MODE" ]; then
    ROOT 'setenforce 1' >/dev/null 2>&1 || true
  fi
  if [ "$WE_ENABLED_ROOT" = "temp_idps" ]; then
    echo "[*] Cleaning up temporary root and restoring safe ADB mode..."
    ROOT "if [ -f $POLICY_BAK ]; then mv -f $POLICY_BAK $POLICY_PATH && chmod 0644 $POLICY_PATH; else rm -f $POLICY_PATH; fi; rm -f /data/local/tmp/temp_root_policy.tar.gz" >/dev/null 2>&1 || true
    ROOT "$ROOT_OFF_CMD" >/dev/null 2>&1 || true
  elif [ "$WE_ENABLED_ROOT" = "toggle" ]; then
    echo "[*] Disabling temporary ADB root..."
    "${ADB[@]}" shell "sh /data/local/voyahmods/toggle_adb_root.sh off" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
  ROOT_MODE="native"
elif "${ADB[@]}" shell "su 0,shell sh -p -c 'id'" 2>/dev/null | grep -q 'uid=0('; then
  ROOT_MODE="su"
elif "${ADB[@]}" shell "[ -f /data/local/voyahmods/toggle_adb_root.sh ]" 2>/dev/null; then
  "${ADB[@]}" shell "sh /data/local/voyahmods/toggle_adb_root.sh on" >/dev/null 2>&1 || true
  sleep 3
  if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
    ROOT_MODE="native"
    WE_ENABLED_ROOT="toggle"
  fi
fi

if [ -z "$ROOT_MODE" ] && [ -f "$TEMP_POLICY" ]; then
  echo "[*] Acquiring temporary root via one-shot XDJA IDPS policy..."
  "${ADB[@]}" shell "if [ -f $POLICY_PATH ]; then cp $POLICY_PATH $POLICY_BAK 2>/dev/null || true; fi" >/dev/null 2>&1 || true
  "${ADB[@]}" push "$TEMP_POLICY" /data/local/tmp/temp_root_policy.tar.gz >/dev/null
  "${ADB[@]}" shell "cp /data/local/tmp/temp_root_policy.tar.gz $POLICY_PATH && chmod 0644 $POLICY_PATH && setprop ctl.restart xdja_idps" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6; do
    sleep 1
    if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
      ROOT_MODE="native"
      WE_ENABLED_ROOT="temp_idps"
      break
    fi
  done
fi

if [ -z "$ROOT_MODE" ]; then
  echo "ERROR: Could not acquire temporary root on the head unit." >&2
  exit 1
fi

ORIG_ENFORCE="$(ROOT 'getenforce' | tr -d '\r')"

echo "Restoring $BAK (SELinux: $ORIG_ENFORCE)"
"${ADB[@]}" push "$BAK" /data/local/tmp/se.db.push >/dev/null
ROOT "am force-stop $PKG; sleep 1; setenforce 0; cp /data/local/tmp/se.db.push $DB && rm -f $DB-wal $DB-shm $DB-journal && chown system:system $DB && chmod 600 $DB && chcon u:object_r:system_app_data_file:s0 $DB && rm -f /data/local/tmp/se.db.*" >/dev/null
if [ "$ORIG_ENFORCE" = "Enforcing" ]; then
  ROOT 'setenforce 1' >/dev/null
fi
ROOT "am startservice $PKG/.service.ScenarioService" >/dev/null

echo "OK: Restored $BAK and restarted ScenarioService."
