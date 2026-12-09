# ColorOS-FCM shared library. Sourced by action.sh / service.sh / lib/*.sh.
# Shell-only via Shizuku/Shevery. No binaries, no reflection.
# System-setting writes are counted against FIX_BUDGET.

GMS="com.google.android.gms"
# Settings and state live outside the module directory (v0.3.2+): files the
# shell writes inside $MODDIR can't be deleted by the module manager app, which
# makes reinstalling/updating fail (Shizuku-Next: NOT_A_MODULE). They also
# survive updates this way. Falls back to $MODDIR when /data/local/tmp is
# not writable.
DATA_DIR="${FCM_DATA_DIR:-/data/local/tmp/coloros_fcm}"
if mkdir -p "$DATA_DIR/config" "$DATA_DIR/state" 2>/dev/null && [ -w "$DATA_DIR/state" ]; then
    if [ ! -f "$DATA_DIR/.seeded" ]; then
        # first run: take the shipped defaults, then any settings an older
        # version kept inside the module directory
        for _sd in "$MODDIR/config" "$MODDIR/state"; do
            [ -d "$_sd" ] || continue
            _dd="$DATA_DIR/${_sd##*/}"
            for _sf in "$_sd"/*; do [ -f "$_sf" ] && cp "$_sf" "$_dd/" 2>/dev/null; done
        done
        : > "$DATA_DIR/.seeded" 2>/dev/null
    fi
    CONFIG_DIR="$DATA_DIR/config"
    STATE_DIR="$DATA_DIR/state"
else
    CONFIG_DIR="$MODDIR/config"
    STATE_DIR="$MODDIR/state"
fi
TARGETS_FILE="$CONFIG_DIR/targets.txt"
HISTORY_FILE="$STATE_DIR/history.jsonl"
LAST_HB_FILE="$STATE_DIR/last-hb.json"
FIX_BUDGET=24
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

# Large dumpsys output must not pass through a variable: Android's sh has no
# printf builtin, and /system/bin/printf fails with "Argument list too long"
# once one argument exceeds 128 KB. Capture to a file and grep the file.
c_tmp() {
    mkdir -p "$STATE_DIR/tmp" 2>/dev/null
    echo "$STATE_DIR/tmp/$1"
}

# One package dump sets _PROBE_STOPPED and _PROBE_NOTIF_PERM.
c_probe_pkg_dump() {
    _pdf="$(c_tmp pkg.txt)"
    dumpsys -t 3 package "$1" > "$_pdf" 2>/dev/null
    if grep -m 1 'User 0:' "$_pdf" | grep -q 'stopped=true'; then
        _PROBE_STOPPED="true"
    else
        _PROBE_STOPPED="false"
    fi
    _nline="$(grep -m 1 'android.permission.POST_NOTIFICATIONS:' "$_pdf")"
    case "$_nline" in
        *'granted=true'*)  _PROBE_NOTIF_PERM="granted" ;;
        *'granted=false'*) _PROBE_NOTIF_PERM="denied" ;;
        *)                 _PROBE_NOTIF_PERM="na" ;;
    esac
    rm -f "$_pdf" 2>/dev/null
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
    _gdf="$(c_tmp gcm.txt)"
    dumpsys -t 3 activity service "$GMS/.gcm.GcmService" > "$_gdf" 2>/dev/null
    if grep -q 'GcmService' "$_gdf"; then
        _GCM_ALIVE="true"
        _GCM_PID="$(grep -m 1 'pid=' "$_gdf" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p')"
        [ -n "$_GCM_PID" ] || _GCM_PID="0"
    else
        _GCM_ALIVE="false"
        _GCM_PID="0"
    fi
    if grep -q 'Is client connected: true' "$_gdf"; then
        _MCS_CONN="true"
    elif grep -q 'Is client connected: false' "$_gdf"; then
        _MCS_CONN="false"
    elif grep -qE '^[[:space:]]*Connected([[:space:]]|$)' "$_gdf"; then
        _MCS_CONN="true"
    elif grep -q 'Not connected' "$_gdf"; then
        _MCS_CONN="false"
    else
        _MCS_CONN="null"
    fi
    _MCS_ALARM="$(grep -m 1 'Reconnect Scheduler Alarm:' "$_gdf" | sed 's/.*Reconnect Scheduler Alarm:[[:space:]]*//')"
    _MCS_ERR=""
    if [ "$_MCS_CONN" != "true" ]; then
        # The per-hour table starts with a "Hour (UTC) | Conns | ..." header;
        # report its newest data row, not the header itself.
        _MCS_ERR="$(awk '/Hour \(UTC\)[[:space:]]*\|/{t=1;next} t&&/^[[:space:]]*[0-9]+[[:space:]]*\|/{r=$0} t&&!/\|/{t=0} END{print r}' "$_gdf" | sed 's/^[[:space:]]*//; s/[[:space:]][[:space:]]*/ /g')"
        [ -n "$_MCS_ERR" ] && _MCS_ERR="UTC $_MCS_ERR"
        if [ -z "$_MCS_ERR" ]; then
            _MCS_ERR="$(grep -E 'Failed connection|Connection failed|Closed:|err:' "$_gdf" | grep -v 'Primary Error' | tail -n 1 | sed 's/^[[:space:]]*//')"
        fi
    fi
    _MCS_LATE="$(grep 'GCM_CONN_ALARM fired' "$_gdf" | tail -n 1 | sed -n 's/.*fired \([0-9][0-9]* ms late\).*/\1/p')"
    rm -f "$_gdf" 2>/dev/null
}

c_gcm_service_alive() {
    dumpsys -t 2 activity services "$GMS" 2>/dev/null | grep -q 'GcmService'
}

# Best-effort count of dynamic GMS ReceiverList entries. -1 means the
# platform output did not expose a recognizable ReceiverList format.
c_gms_dyn_receivers() {
    _bdf="$(c_tmp bcast.txt)"
    dumpsys -t 5 activity broadcasts > "$_bdf" 2>/dev/null
    if [ ! -s "$_bdf" ] || ! grep -q 'ReceiverList' "$_bdf"; then
        rm -f "$_bdf" 2>/dev/null
        echo -1
        return
    fi
    _rc="$(grep -E 'ReceiverList\{.*com\.google\.android\.gms' "$_bdf" | wc -l | tr -d ' ')"
    rm -f "$_bdf" 2>/dev/null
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


# --- v0.3.0: shared with HyperOS-FCM ----------------------------------

# FCM socket on ports 5228-5230 (hex 146C-146E), state 01 = ESTABLISHED.
# Prints true / false / null (null = /proc/net not readable).
c_fcm_socket() {
    _tf="$(c_tmp tcp.txt)"
    cat /proc/net/tcp /proc/net/tcp6 > "$_tf" 2>/dev/null
    if [ ! -s "$_tf" ]; then rm -f "$_tf"; echo "null"; return; fi
    if awk '{print $3, $4}' "$_tf" | grep -Eq ':146[CDE] 01$'; then
        echo "true"
    else
        echo "false"
    fi
    rm -f "$_tf" 2>/dev/null
}

# Ask GMS to reconnect its FCM socket, then kick GTALK/MCS heartbeats to
# GMS and, when installed, the legacy GSF.
c_reconnect() {
    am broadcast -a com.google.android.intent.action.GCM_RECONNECT -p "$GMS" >/dev/null 2>&1
    for _hp in "$GMS" com.google.android.gsf; do
        [ "$_hp" = "$GMS" ] || c_pkg_installed "$_hp" || continue
        am broadcast -a com.google.android.intent.action.GTALK_HEARTBEAT -p "$_hp" >/dev/null 2>&1
        [ "$_hp" = "$GMS" ] || am broadcast -a com.google.android.intent.action.MCS_HEARTBEAT -p "$_hp" >/dev/null 2>&1
    done
    return 0
}

# config/opt_<name> = on|off. Defaults: night=on, bgops=on, conn=off,
# freezer=off.
# config/watch_interval = 30|60|120 (default 60).
c_opt() {
    _ov=""
    [ -f "$CONFIG_DIR/opt_$1" ] && _ov="$(tr -dc 'a-z' < "$CONFIG_DIR/opt_$1" 2>/dev/null)"
    case "$_ov" in on) return 0 ;; off) return 1 ;; esac
    case "$1" in bgops|night) return 0 ;; *) return 1 ;; esac
}

c_watch_interval() {
    _wi=60
    [ -f "$CONFIG_DIR/watch_interval" ] && _wi="$(tr -dc '0-9' < "$CONFIG_DIR/watch_interval" 2>/dev/null)"
    case "$_wi" in 30|60|120) echo "$_wi" ;; *) echo 60 ;; esac
}

c_bgops_blocked() {
    c_probe_appops "$1"
    case "$_OP_BG$_OP_ANYBG" in *ignore*|*deny*) return 0 ;; esac
    return 1
}

c_bgops_allow() {
    c_spend || return 1
    cmd appops set --user 0 "$1" RUN_IN_BACKGROUND allow >/dev/null 2>&1
    cmd appops set --user 0 "$1" RUN_ANY_IN_BACKGROUND allow >/dev/null 2>&1
    ! c_bgops_blocked "$1"
}

# Third-party packages that declare an FCM/GCM receiver or service.
c_scan_fcm_apps() {
    mkdir -p "$STATE_DIR" 2>/dev/null
    {
        cmd package query-receivers --brief -a com.google.android.c2dm.intent.RECEIVE 2>/dev/null
        cmd package query-services --brief -a com.google.firebase.MESSAGING_EVENT 2>/dev/null
    } | sed -n 's#^[[:space:]]*\([A-Za-z][A-Za-z0-9_.]*\)/.*#\1#p' | sort -u > "$STATE_DIR/scan.tmp" 2>/dev/null
    pm list packages -3 2>/dev/null | sed 's/^package://' | sort -u > "$STATE_DIR/scan3.tmp" 2>/dev/null
    comm -12 "$STATE_DIR/scan.tmp" "$STATE_DIR/scan3.tmp" 2>/dev/null || \
        grep -Fxf "$STATE_DIR/scan3.tmp" "$STATE_DIR/scan.tmp" 2>/dev/null
    rm -f "$STATE_DIR/scan.tmp" "$STATE_DIR/scan3.tmp"
}

# --- Night protection: ColorOS "Sleep standby optimization" -----------
# Settings.Secure deepsleep_switch_state: 1 = the battery service may cut
# the network while it thinks you are asleep (overnight push gap).
# null = system default. The original value is saved once and restored
# when the option is turned off.
DS_KEY="deepsleep_switch_state"
DS_ORIG="$STATE_DIR/deepsleep_orig"

c_deepsleep_state() {
    _d="$(settings get secure "$DS_KEY" 2>/dev/null)"
    case "$_d" in ''|null) echo "null" ;; *) echo "$_d" ;; esac
}

c_deepsleep_off() {
    mkdir -p "$STATE_DIR" 2>/dev/null
    [ -f "$DS_ORIG" ] || c_deepsleep_state > "$DS_ORIG"
    c_spend || return 1
    settings put secure "$DS_KEY" 0 >/dev/null 2>&1
    [ "$(c_deepsleep_state)" = "0" ]
}

c_deepsleep_restore() {
    [ -f "$DS_ORIG" ] || return 0
    _o="$(cat "$DS_ORIG" 2>/dev/null)"
    c_spend || return 1
    if [ "$_o" = "null" ]; then
        settings delete secure "$DS_KEY" >/dev/null 2>&1
    else
        settings put secure "$DS_KEY" "$_o" >/dev/null 2>&1
    fi
    rm -f "$DS_ORIG"
}

# --- Cached app freezer (Developer options "Suspend execution for cached
# apps"). Option "freezer", off by default. Takes effect after a reboot.
FZ_KEY="cached_apps_freezer"
FZ_ORIG="$STATE_DIR/freezer_orig"

c_freezer_state() {
    _f="$(settings get global "$FZ_KEY" 2>/dev/null)"
    case "$_f" in ''|null) echo "device_default" ;; *) echo "$_f" ;; esac
}

c_freezer_disable() {
    mkdir -p "$STATE_DIR" 2>/dev/null
    [ -f "$FZ_ORIG" ] || c_freezer_state > "$FZ_ORIG"
    c_spend || return 1
    settings put global "$FZ_KEY" disabled >/dev/null 2>&1
    [ "$(c_freezer_state)" = "disabled" ]
}

c_freezer_restore() {
    [ -f "$FZ_ORIG" ] || return 0
    _o="$(cat "$FZ_ORIG" 2>/dev/null)"
    c_spend || return 1
    if [ "$_o" = "device_default" ]; then
        settings delete global "$FZ_KEY" >/dev/null 2>&1
    else
        settings put global "$FZ_KEY" "$_o" >/dev/null 2>&1
    fi
    rm -f "$FZ_ORIG"
}

# Whether the kernel freezer is actually active right now (read-only).
c_freezer_active() {
    dumpsys activity settings 2>/dev/null | grep -m 1 -i 'use_freezer' | grep -qi 'true'
}

# --- Network reachability of the FCM server --------------------------
# Sets _NET_DNS (resolved address or "") and _NET_TCP (true/false/null).
# TCP: connect within 3 s counts as reachable (nc then waits and is cut
# by timeout, exit 124); a refused/failed connect exits 1.
c_net_probe() {
    _NET_DNS="$(ping -c 1 -W 2 mtalk.google.com 2>/dev/null | sed -n '1s/^PING [^(]*(\([^)]*\)).*/\1/p')"
    if ! command -v nc >/dev/null 2>&1 || ! command -v timeout >/dev/null 2>&1; then
        _NET_TCP="null"; return
    fi
    printf '' | timeout 5 nc -w 3 mtalk.google.com 5228 >/dev/null 2>&1
    case "$?" in
        0|124) _NET_TCP="true" ;;
        *) _NET_TCP="false" ;;
    esac
}
