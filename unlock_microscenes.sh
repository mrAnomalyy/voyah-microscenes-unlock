#!/usr/bin/env bash
# Unlock hidden PHEV micro-scene skills (BU03: Energy Mode, fuel conditions) on VOYAH H53.
# Prerequisites: MicroScenes installed + USB ADB connection.
# Root access is acquired temporarily when needed and automatically disabled on exit.
# Usage: ./unlock_microscenes.sh [-s SERIAL] [--flags BU03] [--all-flags] [--db-version 99.0]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SERIAL=""
EXTRA=()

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
      echo "Usage: $0 [-s SERIAL] [--flags BU03] [--all-flags] [--db-version 99.0]"
      exit 0
      ;;
    *)
      EXTRA+=("$1")
      shift
      ;;
  esac
done

ADB=(adb)
[ -n "$SERIAL" ] && ADB=(adb -s "$SERIAL")

PKG="com.voyah_invent.scenario"
DB="/data/user/0/$PKG/files/sceneengine.db"
POLICY_PATH="/mnt/vendor/persist/xdja_idps/data/update/policy/new_policy"
POLICY_BAK="/data/local/tmp/orig_idps_policy.bak"
TEMP_POLICY="$HERE/tools/temp_root_policy.tar.gz"
ROOT_OFF_CMD='printf "\x30" | dd of=/dev/__properties__/u:object_r:exported2_default_prop:s0 bs=1 seek=6896 count=1 conv=notrunc 2>/dev/null; printf "\x31" | dd of=/dev/__properties__/u:object_r:exported_secure_prop:s0 bs=1 seek=460 count=1 conv=notrunc 2>/dev/null; setprop service.adb.root 0; setprop ctl.restart adbd'

echo "[0/5] Checking ADB connection..."
if ! "${ADB[@]}" get-state >/dev/null 2>&1; then
  echo "ERROR: No ADB device found. Connect USB cable and enable ADB on the head unit." >&2
  "${ADB[@]}" devices
  exit 1
fi

ROOT_MODE=""
WE_ENABLED_ROOT=""
ORIG_ENFORCE=""
WORK_FILE=""

ROOT() {
  if [ "$ROOT_MODE" = "native" ]; then
    "${ADB[@]}" shell "$1"
  else
    "${ADB[@]}" shell "su 0,shell sh -p -c '$1'"
  fi
}

cleanup() {
  [ -n "$WORK_FILE" ] && rm -f "$WORK_FILE"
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

# Auto-detect or temporarily acquire root
if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
  ROOT_MODE="native"
elif "${ADB[@]}" shell "su 0,shell sh -p -c 'id'" 2>/dev/null | grep -q 'uid=0('; then
  ROOT_MODE="su"
elif "${ADB[@]}" shell "[ -f /data/local/voyahmods/toggle_adb_root.sh ]" 2>/dev/null; then
  echo "      Enabling temporary ADB root via toggle_adb_root.sh..."
  "${ADB[@]}" shell "sh /data/local/voyahmods/toggle_adb_root.sh on" >/dev/null 2>&1 || true
  sleep 3
  if "${ADB[@]}" shell id 2>/dev/null | grep -q 'uid=0('; then
    ROOT_MODE="native"
    WE_ENABLED_ROOT="toggle"
  fi
fi

if [ -z "$ROOT_MODE" ]; then
  if [ ! -f "$TEMP_POLICY" ]; then
    echo "ERROR: Temporary root policy not found: $TEMP_POLICY" >&2
    exit 1
  fi
  echo "      Acquiring temporary root via one-shot XDJA IDPS policy..."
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
echo "      Root mode: $ROOT_MODE${WE_ENABLED_ROOT:+ (temporary: $WE_ENABLED_ROOT)}"

mkdir -p "$HERE/backups"
TS="$(date +%Y%m%d-%H%M%S)"
BAK_FILE="$HERE/backups/sceneengine.db.$TS.bak"
WORK_FILE="$HERE/backups/work.$TS.db"

ORIG_ENFORCE="$(ROOT 'getenforce' | tr -d '\r')"

echo "[1/5] Backing up live sceneengine.db (SELinux: $ORIG_ENFORCE)"
ROOT "setenforce 0; cp $DB /data/local/tmp/se.db.pull && chmod 644 /data/local/tmp/se.db.pull" >/dev/null
"${ADB[@]}" pull /data/local/tmp/se.db.pull "$BAK_FILE" >/dev/null
cp "$BAK_FILE" "$WORK_FILE"

echo "[2/5] Patching sceneengine.db"
python3 "$HERE/patch_sceneengine_db.py" --no-backup ${EXTRA[@]+"${EXTRA[@]}"} "$WORK_FILE"

echo "[3/5] Pushing patched DB and restoring owner/mode/SELinux context"
"${ADB[@]}" push "$WORK_FILE" /data/local/tmp/se.db.push >/dev/null
ROOT "am force-stop $PKG; sleep 1; setenforce 0; cp /data/local/tmp/se.db.push $DB && rm -f $DB-wal $DB-shm $DB-journal && chown system:system $DB && chmod 600 $DB && chcon u:object_r:system_app_data_file:s0 $DB && rm -f /data/local/tmp/se.db.*" >/dev/null
if [ "$ORIG_ENFORCE" = "Enforcing" ]; then
  ROOT 'setenforce 1' >/dev/null
fi

echo "[4/5] Restarting ScenarioService (waiting ~20s for SkillCtrl init)"
"${ADB[@]}" shell logcat -c 2>/dev/null || true
ROOT "am startservice $PKG/.service.ScenarioService" >/dev/null
sleep 20

echo "[5/5] Verifying via logcat"
LOG="$("${ADB[@]}" shell 'logcat -d' | tr -d '\r')"
echo "$LOG" | grep -E "now use (local|built-in) skilllist" || true
if echo "$LOG" | grep -q "available skill \[能源模式\](42485)"; then
  echo "OK: Energy Mode (42485) and BU03 skills are unlocked!"
  echo "Backup saved at: $BAK_FILE"
else
  echo "FAIL: Skill 42485 was not found in available skills." >&2
  echo "You can restore the original DB with: ./rollback_microscenes.sh ${SERIAL:+-s $SERIAL }\"$BAK_FILE\"" >&2
  exit 1
fi
