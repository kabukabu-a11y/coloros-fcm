#!/system/bin/sh
# ColorOS-FCM report: save one text file with everything needed to look
# into a missed push (device, settings, check result, service log,
# history). Account data and message contents are not collected.
# Prints the path of the saved file.

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1
c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_f="$STATE_DIR/report-$(date '+%Y%m%d-%H%M%S' 2>/dev/null).txt"
ls -t "$STATE_DIR"/report-*.txt 2>/dev/null | tail -n +4 | while read -r _old; do rm -f "$_old"; done
{
    echo "# ColorOS-FCM report $(date '+%F %T %z' 2>/dev/null)"
    echo "module=$(sed -n 's/^version=//p' "$MODDIR/module.prop")"
    echo "model=$(getprop ro.product.model) · android=$(getprop ro.build.version.release) · build=$(getprop ro.build.display.id)"
    echo "colorOS=$(getprop ro.build.version.oplusrom) · region=$(getprop ro.oplus.regionmark)"
    echo "gms=$(dumpsys package "$GMS" 2>/dev/null | grep -m 1 versionName | tr -d ' ')"
    echo
    echo "## settings"
    echo "google_restric_info=$(c_restric_info)"
    echo "$DS_KEY=$(c_deepsleep_state)"
    echo "$FZ_KEY=$(c_freezer_state)"
    echo "private_dns_mode=$(settings get global private_dns_mode 2>/dev/null) · private_dns_specifier=$(settings get global private_dns_specifier 2>/dev/null)"
    echo "doze deep=$(dumpsys deviceidle get deep 2>/dev/null) · light=$(dumpsys deviceidle get light 2>/dev/null)"
    sh "$MODDIR/lib/opts.sh" list 2>/dev/null
    echo
    echo "## check"
    CHECK_SRC=report sh "$MODDIR/lib/check.sh" 2>&1
    echo
    echo "## GcmService"
    dumpsys -t 5 activity service "$GMS/.gcm.GcmService" 2>/dev/null | head -n 80
    echo
    echo "## service.log (last 60)"
    tail -n 60 "$STATE_DIR/service.log" 2>/dev/null
    echo
    echo "## history (last 20)"
    tail -n 20 "$HISTORY_FILE" 2>/dev/null
} > "$_f" 2>&1
echo "report saved: $_f"
echo "共有前に中身を確認してください（端末名・アプリ名が含まれます）"
