#!/system/bin/sh
# zte_block.sh - LAVA S91 (LT4901) reset-proof boot hook (overlay.d in init_boot ramdisk).
# Runs at every boot from init ("on early-init") and stays resident as a light watchdog:
#   Phase A (as soon as the package service is up, before the setup wizard can enroll):
#     - disable zero-touch components + ManagedProvisioning + GMS update components
#     - ota_disable_automatic_update=1
#   Phase B (after sys.boot_completed=1):
#     - lock zero_touch_prefs.xml (0 bytes, 0444, chattr +i) once the GMS data dir exists
#     - disable DeviceLockController if enabled
#     - uninstall the bloat list for user 0 (with retries + verification)
#   Watchdog: every 45 s re-check; re-apply anything that got flipped back.
LOG=/data/local/tmp/zte_block.log
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

BLOAT="com.google.android.apps.youtube.music com.google.android.apps.youtube.kids com.google.android.videos com.google.android.apps.books com.google.android.apps.kids.home com.google.android.apps.bard in.lavamobiles.lavacare com.google.android.apps.tachyon com.google.android.apps.safetyhub com.google.android.projection.gearhead com.google.android.healthconnect.controller com.google.android.feedback com.google.android.apps.wellbeing com.sales.tracker com.pri.smartfloatball com.mediatek.engineermode com.mediatek.aovtestapp com.mediatek.ygps com.mediatek.mdmlsample com.sprd.agingtest com.comm.dramtest com.debug.loggerui com.android.dialer"

disable_all() {
  pm disable com.google.android.gms/.enterprise.zerotouch.ui.FactoryResetActivity >/dev/null 2>&1
  pm disable com.google.android.gms/.enterprise.zerotouch.businesslogic.ZeroTouchGmsTaskService >/dev/null 2>&1
  pm disable com.android.managedprovisioning >/dev/null 2>&1
  pm disable com.google.android.gms/.update.SystemUpdateActivity >/dev/null 2>&1
  pm disable com.google.android.gms/.update.SystemUpdateService >/dev/null 2>&1
  pm disable com.google.android.gms/.update.SystemUpdateGcmTaskService >/dev/null 2>&1
  pm disable com.google.android.gms/.update.SystemUpdatePersistentListenerService >/dev/null 2>&1
  pm disable com.google.android.gms/.update.OtaSuggestionActivity >/dev/null 2>&1
  pm disable com.google.android.gms/.update.resumeonreboot.ResumeOnRebootEscrowService >/dev/null 2>&1
  pm disable com.google.android.gms/.update.UucNotificationReceiverService >/dev/null 2>&1
  settings put global ota_disable_automatic_update 1 >/dev/null 2>&1
}

counts() {
  R=$(dumpsys package com.google.android.gms 2>/dev/null | awk '
    /disabledComponents:/ { f=1; next }
    f && /^        [^ ]/ {
      l = tolower($0);
      if (l ~ /zerotouch/) z++;
      if ($0 ~ /update\.(SystemUpdateActivity|SystemUpdateService|SystemUpdateGcmTaskService|SystemUpdatePersistentListenerService|OtaSuggestionActivity|resumeonreboot\.ResumeOnRebootEscrowService)/) u++;
      next
    }
    f { exit }
    END { print z+0, u+0 }')
  ZT=$(echo "$R" | awk '{print $1}')
  UPD=$(echo "$R" | awk '{print $2}')
}

lock_prefs() {
  D=/data/data/com.google.android.gms
  [ -d "$D" ] || return 1
  if [ ! -d "$D/shared_prefs" ]; then
    mkdir -p "$D/shared_prefs"
    chown $(stat -c %u:%g "$D") "$D/shared_prefs" 2>/dev/null
    chmod 771 "$D/shared_prefs" 2>/dev/null
  fi
  P="$D/shared_prefs/zero_touch_prefs.xml"
  if lsattr "$P" 2>/dev/null | awk '{print $1}' | grep -q 'i'; then return 0; fi
  [ -e "$P" ] || touch "$P"
  chattr -i "$P" 2>/dev/null
  echo -n "" > "$P"
  chmod 444 "$P"
  if chattr +i "$P" 2>/dev/null; then log "prefs locked"; else log "prefs chattr failed"; fi
  return 0
}

debloat() {
  round=0; left=-1
  while [ "$round" -lt 3 ]; do
    round=$((round+1))
    for p in $BLOAT; do
      if pm list packages 2>/dev/null | grep -q "^package:$p\$"; then
        pm uninstall --user 0 "$p" >/dev/null 2>&1
      fi
    done
    left=0
    for p in $BLOAT; do
      pm list packages 2>/dev/null | grep -q "^package:$p\$" && left=$((left+1))
    done
    [ "$left" -eq 0 ] && break
    sleep 2
  done
  log "debloat remaining=$left rounds=$round"
}

# --- wait for /data, then for package service ---
n=0
while [ ! -d /data/local/tmp ] && [ "$n" -lt 240 ]; do n=$((n+1)); sleep 0.5; done
log "hook start uid=$(id -u) ctx=$(cat /proc/self/attr/current 2>/dev/null) datawait=$((n/2))s"

i=0
while [ "$i" -lt 480 ]; do
  if service check package 2>/dev/null | grep -q 'package: found'; then break; fi
  i=$((i+1)); sleep 0.5
done
log "package service ready after $((i/2))s"

disable_all
counts
log "phase A done: zerotouch_disabled=$ZT update_disabled=$UPD ota=$(settings get global ota_disable_automatic_update 2>/dev/null)"

# --- wait for boot completed ---
j=0
while [ "$j" -lt 480 ]; do
  [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] && break
  j=$((j+1)); sleep 0.5
done
log "boot_completed after $((j/2))s"

# --- wait for the GMS data dir (may be missing on first boot after factory reset) ---
k=0
while [ ! -d /data/data/com.google.android.gms ] && [ "$k" -lt 360 ]; do k=$((k+1)); sleep 0.5; done
log "gms data dir wait=$((k/2))s"
lock_prefs

if pm list packages -e 2>/dev/null | grep -q '^package:com.android.devicelockcontroller$'; then
  pm disable-user --user 0 com.android.devicelockcontroller >/dev/null 2>&1
fi

debloat
log "phase B done; watchdog active"

# --- watchdog ---
while true; do
  sleep 45
  counts
  ota=$(settings get global ota_disable_automatic_update 2>/dev/null)
  if [ "$ZT" -lt 2 ] || [ "$UPD" -lt 6 ] || [ "$ota" != "1" ]; then
    log "watchdog re-apply: zt=$ZT upd=$UPD ota=$ota"
    disable_all
  fi
  lock_prefs
  left=0
  for p in $BLOAT; do
    pm list packages 2>/dev/null | grep -q "^package:$p\$" && left=$((left+1))
  done
  if [ "$left" -gt 0 ]; then
    log "watchdog debloat: $left present"
    debloat
  fi
done
