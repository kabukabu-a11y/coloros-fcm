# ColorOS-FCM shared library. Sourced by action.sh / service.sh / lib/*.sh.
# Shell-only via Shizuku/Shevery. No binaries, no reflection.
# System-setting writes are counted against FIX_BUDGET.

GMS="com.google.android.gms"
STATE_DIR="$MODDIR/state"
CONFIG_DIR="$MODDIR/config"
TARGETS_FILE="$CONFIG_DIR/targets.txt"
HISTORY_FILE="$STATE_DIR/history.jsonl"
LAST_HB_FILE="$STATE_DIR/last-hb.json"
FIX_BUDGET=16
_BUDGET_LEFT=${_BUDGET_LEFT:-$FIX_BUDGET}

c_log() { echo "[coloros-fcm] $*"; }
c_head() { echo ""; echo "== $* =="; }

c_identity_guard() {
    _uid="$(id -u 2>/dev/null)"
    if [ "$_uid" != "2000" ] && [ "$_uid" != "0" ]; then
        echo "[x] uid=$_uid : Shizuku(ADB) 経由の shell uid 2000、または root モードの Shizuku で実行してください"
        return 1
    fi
    return 0
}

c_boot_count() {
    _bc="$(settings get global boot_count 2>/dev/null)"
    case "$_bc" in ''|null|*[!0-9]*) echo 0 ;; *) echo "$_bc" ;; esac
}

c_epoch() {
    _ep="$(date '+%s' 2>/dev/null)"
    case "$_ep" in ''|*[!0-9]*) echo 0 ;; *) echo "$_ep" ;; esac
}

c_json_esc() {
    printf '%s' "$1" | tr '\r\n\t' '   ' | sed 's/\\/\\\\/g; s/"/\\"/g'
}

# Targets = GMS (fixed, always first) + validated user list.
c_load_targets() {
    echo "$GMS"
    if [ -f "$TARGETS_FILE" ]; then
        while IFS= read -r _line; do
            case "$_line" in ''|'#'*) continue ;; esac
            [ "$_line" = "$GMS" ] && continue
            printf '%s\n' "$_line" | grep -Eq '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$' || continue
            echo "$_line"
        done < "$TARGETS_FILE"
    fi
}

c_pkg_installed() { cmd package path "$1" >/dev/null 2>&1; }

# One package dump sets _PROBE_STOPPED and _PROBE_NOTIF_PERM.
c_probe_pkg_dump() {
    _pd="$(dumpsys -t 3 package "$1" 2>/dev/null)"
    if printf '%s\n' "$_pd" | grep -m 1 'User 0:' | grep -q 'stopped=true'; then
        _PROBE_STOPPED="true"
    else
        _PROBE_STOPPED="false"
    fi
    _nline="$(printf '%s\n' "$_pd" | grep -m 1 'android.permission.POST_NOTIFICATIONS:')"
    case "$_nline" in
        *'granted=true'*)  _PROBE_NOTIF_PERM="granted" ;;
        *'granted=false'*) _PROBE_NOTIF_PERM="denied" ;;
        *)                 _PROBE_NOTIF_PERM="na" ;;
    esac
}

c_pkg_stopped() {
    dumpsys -t 3 package "$1" 2>/dev/null | grep -m 1 'User 0:' | grep -q 'stopped=true'
}

# One appops query per package; absent ops remain "default" and are not
# treated as a denial. Sets _OP_NOTIF, _OP_BG and _OP_ANYBG.
c_probe_appops() {
    _ops="$(cmd appops get "$1" 2>/dev/null)"
    _OP_NOTIF="$(printf '%s\n' "$_ops" | grep -m 1 'POST_NOTIFICATION:' | sed 's/.*POST_NOTIFICATION:[[:space:]]*//; s/[;[:space:]].*//')"
    _OP_BG="$(printf '%s\n' "$_ops" | grep -m 1 'RUN_IN_BACKGROUND:' | sed 's/.*RUN_IN_BACKGROUND:[[:space:]]*//; s/[;[:space:]].*//')"
    _OP_ANYBG="$(printf '%s\n' "$_ops" | grep -m 1 'RUN_ANY_IN_BACKGROUND:' | sed 's/.*RUN_ANY_IN_BACKGROUND:[[:space:]]*//; s/[;[:space:]].*//')"
    [ -n "$_OP_NOTIF" ] || _OP_NOTIF="default"
    [ -n "$_OP_BG" ] || _OP_BG="default"
    [ -n "$_OP_ANYBG" ] || _OP_ANYBG="default"
}

c_unstop_supported() { cmd package help 2>/dev/null | grep -q 'unstop'; }

c_spend() {
    if [ "$_BUDGET_LEFT" -le 0 ]; then
        echo "[!] コマンド予算($FIX_BUDGET)を使い切りました。以降のシステム設定変更はしません"
        return 1
    fi
    _BUDGET_LEFT=$((_BUDGET_LEFT - 1))
    return 0
}

c_unstop() {
    c_unstop_supported || return 1
    c_spend || return 1
    cmd package unstop --user 0 "$1" >/dev/null 2>&1
}

# Parse Android's `Broadcast completed: result=<int>` without treating
# result=0 as proof of a server connection. -99 means no result was parsed.
_c_bc_rc() {
    _r="$(printf '%s\n' "$1" | sed -n 's/.*Broadcast completed: result=\([-0-9][0-9]*\).*/\1/p' | tail -n 1)"
    case "$_r" in ''|*[!0-9-]*) echo -99 ;; *) echo "$_r" ;; esac
}

# Send the three observed heartbeat broadcasts and persist their result
# codes plus an independent post-send MCS connection probe.
c_heartbeat_3() {
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    _o1="$(am broadcast -a com.google.android.intent.action.MCS_HEARTBEAT -p "$GMS" 2>&1)"
    _rc1="$(_c_bc_rc "$_o1")"
    _o2="$(am broadcast -a com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW -p "$GMS" 2>&1)"
    _rc2="$(_c_bc_rc "$_o2")"
    _o3="$(am broadcast -a com.google.android.gms.gcm.SEND -n "$GMS/$GMS.gcm.GcmSenderProxy" 2>&1)"
    _rc3="$(_c_bc_rc "$_o3")"
    _ts="$(date '+%F %T' 2>/dev/null)"
    c_probe_mcs
    _HB_RC1="$_rc1"; _HB_RC2="$_rc2"; _HB_RC3="$_rc3"; _HB_TS="$_ts"; _HB_CONN="$_MCS_CONN"
    printf '{"ts":"%s","mcs_rc":%s,"now_rc":%s,"proxy_rc":%s,"mcs_connected":%s}\n' \
        "$(c_json_esc "$_ts")" "$_rc1" "$_rc2" "$_rc3" "$_MCS_CONN" > "$LAST_HB_FILE" 2>/dev/null || true
    [ "$_rc1" != "-99" ] || [ "$_rc2" != "-99" ] || [ "$_rc3" != "-99" ]
}

# Backward-compatible wrapper for watch.sh and service.sh.
c_heartbeat() { c_heartbeat_3; }

# Probe GcmService and parse the connection state, PID, reconnect alarm,
# latest connection error and alarm lateness where the OS exposes them.
c_probe_mcs() {
    _gd="$(dumpsys -t 3 activity service "$GMS/.gcm.GcmService" 2>/dev/null)"
    if printf '%s\n' "$_gd" | grep -q 'GcmService'; then
        _GCM_ALIVE="true"
        _GCM_PID="$(printf '%s\n' "$_gd" | grep -m 1 'pid=' | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p')"
        [ -n "$_GCM_PID" ] || _GCM_PID="0"
    else
        _GCM_ALIVE="false"
        _GCM_PID="0"
    fi
    if printf '%s\n' "$_gd" | grep -q 'Is client connected: true'; then
        _MCS_CONN="true"
    elif printf '%s\n' "$_gd" | grep -q 'Is client connected: false'; then
        _MCS_CONN="false"
    elif printf '%s\n' "$_gd" | grep -qE '^[[:space:]]*Connected([[:space:]]|$)'; then
        _MCS_CONN="true"
    elif printf '%s\n' "$_gd" | grep -q 'Not connected'; then
        _MCS_CONN="false"
    else
        _MCS_CONN="null"
    fi
    _MCS_ALARM="$(printf '%s\n' "$_gd" | grep -m 1 'Reconnect Scheduler Alarm:' | sed 's/.*Reconnect Scheduler Alarm:[[:space:]]*//')"
    _MCS_ERR=""
    if [ "$_MCS_CONN" != "true" ]; then
        _MCS_ERR="$(printf '%s\n' "$_gd" | grep -E 'Failed connection|Closed|Error|err:' | tail -n 1 | sed 's/^[[:space:]]*//')"
    fi
    _MCS_LATE="$(printf '%s\n' "$_gd" | grep 'GCM_CONN_ALARM fired' | tail -n 1 | sed -n 's/.*fired \([0-9][0-9]* ms late\).*/\1/p')"
}

c_gcm_service_alive() {
    dumpsys -t 2 activity services "$GMS" 2>/dev/null | grep -q 'GcmService'
}

# Best-effort count of dynamic GMS ReceiverList entries. -1 means the
# platform output did not expose a recognizable ReceiverList format.
c_gms_dyn_receivers() {
    _bd="$(dumpsys -t 3 activity broadcasts 2>/dev/null)"
    if [ -z "$_bd" ] || ! printf '%s\n' "$_bd" | grep -q 'ReceiverList'; then
        echo -1
        return
    fi
    _rc="$(printf '%s\n' "$_bd" | grep -E 'ReceiverList\{.*com\.google\.android\.gms' | wc -l | tr -d ' ')"
    case "$_rc" in ''|*[!0-9]*) echo -1 ;; *) echo "$_rc" ;; esac
}

c_history_append() {
    mkdir -p "$STATE_DIR" 2>/dev/null || return 0
    printf '%s\n' "$1" >> "$HISTORY_FILE" 2>/dev/null || return 0
    _lines="$(wc -l < "$HISTORY_FILE" 2>/dev/null | tr -d ' ')"
    case "$_lines" in
        ''|*[!0-9]*) ;;
        *)
            if [ "$_lines" -gt 60 ]; then
                tail -n 60 "$HISTORY_FILE" > "$HISTORY_FILE.tmp" 2>/dev/null && \
                    mv "$HISTORY_FILE.tmp" "$HISTORY_FILE" 2>/dev/null || true
            fi
            ;;
    esac
}

# --- ColorOS specific -------------------------------------------------

c_restric_info() {
    _v="$(settings get secure google_restric_info 2>/dev/null)"
    case "$_v" in ''|null) echo "null" ;; *) echo "$_v" ;; esac
}

c_restric_off() {
    c_spend || return 1
    settings put secure google_restric_info 0 >/dev/null 2>&1
}

c_whitelisted() {
    dumpsys deviceidle whitelist 2>/dev/null | grep -Fq ",$1,"
}

c_whitelist_add() {
    c_spend || return 1
    cmd deviceidle whitelist "+$1" >/dev/null 2>&1
}

c_bucket() {
    _b="$(am get-standby-bucket "$1" 2>/dev/null | grep -o '[0-9][0-9]*' | tail -n 1)"
    case "$_b" in ''|*[!0-9]*) echo -1 ;; *) echo "$_b" ;; esac
}

c_bucket_label() {
    case "$1" in
        5) echo "exempted" ;;
        10) echo "active" ;;
        20) echo "working_set" ;;
        30) echo "frequent" ;;
        40) echo "rare" ;;
        45) echo "never" ;;
        50) echo "restricted" ;;
        *) echo "unknown($1)" ;;
    esac
}

c_bucket_ok() { [ "$1" = "5" ] || [ "$1" = "10" ]; }

c_bucket_pin_active() {
    c_spend || return 1
    am set-standby-bucket "$1" active >/dev/null 2>&1
    [ "$(c_bucket "$1")" = "10" ]
}
