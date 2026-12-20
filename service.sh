#!/system/bin/sh
MODDIR="${0%/*}"
SFILE="/metadata/skyward/settings.json"

(
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 2
    done
    sleep 2
    if [ -f "$SFILE" ] && grep -q '"follow_system_theme"[[:space:]]*:[[:space:]]*true' "$SFILE"; then
        sh "$MODDIR/bin/skyward-helper.sh" sync_system_theme >/dev/null 2>&1 || true
    fi
) &
