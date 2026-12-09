#!/system/bin/sh
# ColorOS-FCM scan: list third-party apps that use FCM/GCM, with whether
# each is already a target (read-only).
# Output: one JSON line  {"apps":[{"pkg":..,"target":..},..]}

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1
c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_tg="$(c_load_targets)"
_out=""
for pkg in $(c_scan_fcm_apps); do
    _t=false
    printf '%s\n' "$_tg" | grep -qx "$pkg" && _t=true
    [ -n "$_out" ] && _out="$_out,"
    _out="$_out{\"pkg\":\"$(c_json_esc "$pkg")\",\"target\":$_t}"
done
echo "SCAN: {\"apps\":[$_out]}"
