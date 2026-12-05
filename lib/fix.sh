#!/system/bin/sh
# ColorOS-FCM fix: clear stopped flags, lift the ColorOS GMS restriction,
# add targets to the Doze whitelist, pin standby buckets and send heartbeats.
# Usage: fix.sh [--hb-only]

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_hb_only=0
[ "${1:-}" = "--hb-only" ] && _hb_only=1
_ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
_fixed=0
_actions=""
_add_act() {
    [ -n "$_actions" ] && _actions="$_actions,"
    _actions="$_actions\"$(c_json_esc "$1")\""
}

if [ "$_hb_only" = "1" ]; then
    c_head "GCM heartbeat broadcasts (3 kinds)"
    c_heartbeat_3 || true
    echo "MCS_HEARTBEAT result=$_HB_RC1 · ACTION_HEARTBEAT_NOW result=$_HB_RC2 · GcmSenderProxy SEND result=$_HB_RC3"
    echo "MCS接続状態（送信後の別診断）=$_HB_CONN ※broadcast result=0 はサーバー接続成功を意味しません"
    c_history_append "{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"heartbeat\",\"issues\":[],\"fixed\":0,\"actions\":[\"hb:mcs=$_HB_RC1,now=$_HB_RC2,proxy=$_HB_RC3\"],\"mcs_connected\":$_HB_CONN}"
    exit 0
fi

c_head "ColorOS-FCM 修復 (fix)"

# 1) ColorOS GMS wakelock restriction
if [ "$(c_restric_info)" != "0" ]; then
    if c_restric_off && [ "$(c_restric_info)" = "0" ]; then
        echo "[o] google_restric_info を 0 にしました（制限オフ・確認済み）"
        _fixed=$((_fixed + 1)); _add_act "restric->0"
    else
        echo "[x] google_restric_info の変更に失敗/未確認"
    fi
else
    echo "[o] google_restric_info=0（制限オフのまま）"
fi

# 2) Per-target safe repairs: unstop + Doze whitelist + standby bucket.
for pkg in $(c_load_targets); do
    c_pkg_installed "$pkg" || continue
    if c_pkg_stopped "$pkg"; then
        if c_unstop "$pkg" && ! c_pkg_stopped "$pkg"; then
            echo "[o] $pkg : unstop 成功（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "unstop:$pkg"
        else
            echo "[x] $pkg : unstop 失敗/未確認"
        fi
    fi
    if ! c_whitelisted "$pkg"; then
        if c_whitelist_add "$pkg" && c_whitelisted "$pkg"; then
            echo "[o] $pkg : Doze ホワイトリストに追加（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "whitelist:$pkg"
        else
            echo "[x] $pkg : ホワイトリスト追加に失敗/未確認"
        fi
    fi
    _bk="$(c_bucket "$pkg")"
    if ! c_bucket_ok "$_bk" && [ "$_bk" != "-1" ]; then
        if c_bucket_pin_active "$pkg"; then
            echo "[o] $pkg : スタンバイバケットを active に固定（確認済み）"
            _fixed=$((_fixed + 1)); _add_act "bucket_active:$pkg"
        else
            echo "[x] $pkg : バケット固定に失敗/未確認（現在: $(c_bucket_label "$(c_bucket "$pkg")")）"
        fi
    fi
done

# 3) Wake the push chain if a repair was made or GMS/MCS is unhealthy.
c_probe_mcs
_need_hb=0
[ "$_fixed" -gt 0 ] && _need_hb=1
[ "$_GCM_ALIVE" != "true" ] && _need_hb=1
[ "$_MCS_CONN" = "false" ] && _need_hb=1
if [ "$_need_hb" = "1" ]; then
    c_heartbeat_3 || true
    echo "[i] heartbeat broadcast results: MCS=$_HB_RC1 · NOW=$_HB_RC2 · PROXY=$_HB_RC3"
    echo "[i] 送信後のMCS接続状態=$_HB_CONN（result codeとは別の診断）"
    _add_act "hb:mcs=$_HB_RC1,now=$_HB_RC2,proxy=$_HB_RC3"
fi

_actions_json="$_actions"
[ -n "$_actions_json" ] || _actions_json=""
c_history_append "{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"fix\",\"mcs_connected\":$_MCS_CONN,\"gcm_alive\":$_GCM_ALIVE,\"restric\":\"$(c_json_esc "$(c_restric_info)")\",\"issues\":[],\"fixed\":$_fixed,\"actions\":[$_actions_json]}"
echo "fix done: changes=$_fixed"
exit 0
