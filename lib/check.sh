#!/system/bin/sh
# ColorOS-FCM check: read-only health report for GMS + configured targets.
# Prints a human report and a final one-line JSON, and persists state/.

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1

c_identity_guard || exit 1
mkdir -p "$STATE_DIR" 2>/dev/null || exit 1

_src="${CHECK_SRC:-manual}"
_ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
_bc="$(c_boot_count)"
_j_restric="$(c_restric_info)"
_j_sock="$(c_fcm_socket)"
_o_conn=false; c_opt conn && _o_conn=true
_o_bg=false; c_opt bgops && _o_bg=true
_o_wi="$(c_watch_interval)"
_o_night=false; c_opt night && _o_night=true
_o_fz=false; c_opt freezer && _o_fz=true
_j_ds="$(c_deepsleep_state)"
_j_fz="$(c_freezer_state)"
_j_fza=false; c_freezer_active && _j_fza=true
c_net_probe
c_probe_mcs
_dyn_recv="$(c_gms_dyn_receivers)"

_j_targets=""
_j_first=1
_j_gms_stopped=false
_issues=""
_add_issue() {
    [ -n "$_issues" ] && _issues="$_issues,"
    _issues="$_issues\"$(c_json_esc "$1")\""
}

c_head "ColorOS-FCM 診断 (check)"
echo "ts=$_ts · boot_count=$_bc · google_restric_info=$_j_restric （0=制限オフが正常）"
if [ "$_j_restric" != "0" ]; then
    echo "[!] ColorOS の GMS WakeLock 制限が有効です (google_restric_info=$_j_restric)"
    _add_issue "restric=$_j_restric"
fi
case "$_j_ds" in
    0) echo "[o] 睡眠待機最適化 ($DS_KEY) : オフ" ;;
    *) if [ "$_o_night" = "true" ]; then
           echo "[x] 睡眠待機最適化 ($DS_KEY=$_j_ds) : 夜間に通信が切られる可能性"; _add_issue "deepsleep=$_j_ds"
       else
           echo "[!] 睡眠待機最適化 ($DS_KEY=$_j_ds) : 夜間保護オフ"
       fi ;;
esac
echo "[i] キャッシュ済みアプリの一時停止 : 設定=$_j_fz · 現在の動作=$( [ "$_j_fza" = "true" ] && echo 有効 || echo 無効/不明)"
case "$_j_sock" in
    true)  echo "[o] FCM ソケット (5228-5230) : ESTABLISHED" ;;
    false) echo "[x] FCM ソケット (5228-5230) : 確立なし"; _add_issue "no_fcm_socket" ;;
    *)     echo "[i] FCM ソケット : /proc/net を読めず確認不可" ;;
esac
if [ -z "$_NET_DNS" ]; then
    echo "[x] mtalk.google.com : 名前解決できない（DNS / ネットワーク側の問題）"; _add_issue "dns_fail"
else
    case "$_NET_TCP" in
        true)  echo "[o] mtalk.google.com ($_NET_DNS):5228 : 接続可" ;;
        false) echo "[x] mtalk.google.com ($_NET_DNS):5228 : 接続できない（ポート遮断や経路の問題）"; _add_issue "tcp5228_fail" ;;
        *)     echo "[i] mtalk.google.com ($_NET_DNS) : nc が無く 5228 の接続確認は省略" ;;
    esac
fi
echo "[i] オプション : 夜間保護=$_o_night · 接続保護=$_o_conn · BG許可=$_o_bg · フリーザー無効化=$_o_fz · 監視間隔=${_o_wi}s"

if [ "$_GCM_ALIVE" = "true" ]; then
    echo "[o] GcmService : 稼働中 (pid=$_GCM_PID)"
else
    echo "[x] GcmService : 応答なし（プッシュ経路が落ちている可能性）"
    _add_issue "gcm_down"
fi
case "$_MCS_CONN" in
    true) echo "[o] MCS 接続   : Connected" ;;
    false)
        echo "[x] MCS 接続   : Not connected${_MCS_ALARM:+ · 再接続=$_MCS_ALARM}"
        [ -n "$_MCS_ERR" ] && echo "    - 直近エラー: $_MCS_ERR"
        [ -n "$_MCS_LATE" ] && echo "    - アラーム遅延: $_MCS_LATE"
        _add_issue "mcs_disconnected"
        ;;
    *) echo "[!] MCS 接続   : 状態不明" ;;
esac
if [ "$_dyn_recv" = "-1" ]; then
    echo "[!] GMS 動的レシーバー数 : 取得不可（OSのdumpsys形式が未対応の可能性）"
elif [ "$_dyn_recv" = "0" ]; then
    echo "[!] GMS 動的レシーバー数 : 0件（dumpsys出力からの推定値）"
    _add_issue "dyn_recv=0"
else
    echo "[o] GMS 動的レシーバー数 : $_dyn_recv件（dumpsys出力からの推定値）"
fi

for pkg in $(c_load_targets); do
    if ! c_pkg_installed "$pkg"; then
        echo "[!] $pkg : 未インストール"
        _st_json='"missing"'; _wl_json=false; _bk=-1
        _np="na"; _on="default"; _ob="default"; _oa="default"
        _add_issue "missing:$pkg"
    else
        c_probe_pkg_dump "$pkg"
        c_probe_appops "$pkg"
        _st_json="$_PROBE_STOPPED"
        _np="$_PROBE_NOTIF_PERM"
        _on="$_OP_NOTIF"; _ob="$_OP_BG"; _oa="$_OP_ANYBG"
        if [ "$_PROBE_STOPPED" = "true" ]; then
            echo "[x] $pkg : stopped=true（放送を受け取れません）"
            [ "$pkg" = "$GMS" ] && _j_gms_stopped=true
            _add_issue "stopped:$pkg"
        else
            echo "[o] $pkg : stopped=false"
        fi
        if c_whitelisted "$pkg"; then
            _wl_json=true
        else
            _wl_json=false
            echo "    - Doze ホワイトリスト未登録"
            _add_issue "no_wl:$pkg"
        fi
        _bk="$(c_bucket "$pkg")"
        if ! c_bucket_ok "$_bk" && [ "$_bk" != "-1" ]; then
            echo "    - スタンバイバケット: $(c_bucket_label "$_bk")（active/exempted ではない）"
            _add_issue "bucket:$pkg=$_bk"
        fi
        if [ "$_np" = "denied" ] || [ "$_on" = "ignore" ] || [ "$_on" = "deny" ]; then
            echo "    [!] 通知権限に制限あり (permission=$_np, appop=$_on)"
            _add_issue "notif_blocked:$pkg"
        fi
        if [ "$_ob" = "ignore" ] || [ "$_ob" = "deny" ] || [ "$_oa" = "ignore" ] || [ "$_oa" = "deny" ]; then
            echo "    [!] バックグラウンド実行制限あり (RUN_IN_BACKGROUND=$_ob, RUN_ANY_IN_BACKGROUND=$_oa)"
            _add_issue "bg_blocked:$pkg"
        fi
    fi
    [ "$_j_first" = "1" ] || _j_targets="$_j_targets,"
    _j_first=0
    _j_targets="$_j_targets{\"pkg\":\"$(c_json_esc "$pkg")\",\"stopped\":$_st_json,\"whitelisted\":$_wl_json,\"bucket\":$_bk,\"notif_perm\":\"$(c_json_esc "$_np")\",\"op_notif\":\"$(c_json_esc "$_on")\",\"op_bg\":\"$(c_json_esc "$_ob")\",\"op_any_bg\":\"$(c_json_esc "$_oa")\"}"
done

_last_hb="null"
if [ -f "$LAST_HB_FILE" ]; then
    _hb_line="$(head -n 1 "$LAST_HB_FILE" 2>/dev/null)"
    case "$_hb_line" in \{*\}) _last_hb="$_hb_line" ;; esac
fi

_json="{\"schema\":3,\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"$(c_json_esc "$_src")\",\"boot_count\":$_bc,\"restric_info\":\"$(c_json_esc "$_j_restric")\",\"deepsleep\":\"$(c_json_esc "$_j_ds")\",\"freezer\":\"$(c_json_esc "$_j_fz")\",\"freezer_active\":$_j_fza,\"fcm_socket\":$_j_sock,\"net_dns\":\"$(c_json_esc "$_NET_DNS")\",\"net_tcp\":$_NET_TCP,\"opts\":{\"night\":$_o_night,\"conn\":$_o_conn,\"bgops\":$_o_bg,\"freezer\":$_o_fz,\"watch\":$_o_wi},\"gms_stopped\":$_j_gms_stopped,\"gcm_alive\":$_GCM_ALIVE,\"gcm_pid\":$_GCM_PID,\"dyn_receivers\":$_dyn_recv,\"mcs_connected\":$_MCS_CONN,\"mcs_alarm\":\"$(c_json_esc "$_MCS_ALARM")\",\"mcs_err\":\"$(c_json_esc "$_MCS_ERR")\",\"mcs_late\":\"$(c_json_esc "$_MCS_LATE")\",\"last_hb\":$_last_hb,\"issues\":[$_issues],\"targets\":[$_j_targets]}"
echo "JSON: $_json"
printf '%s\n' "$_json" > "$STATE_DIR/last-check.json"

# Keep every manual/action/fix check. The patrol loop records only changed
# states; this prevents a persistent problem from filling history every 15m.
_sig="$_j_restric|$_j_ds|$_j_sock|$_GCM_ALIVE|$_MCS_CONN|$_dyn_recv|$_issues|$_j_targets"
_prev_sig=""
[ -f "$STATE_DIR/last_sig" ] && _prev_sig="$(cat "$STATE_DIR/last_sig" 2>/dev/null)"
printf '%s' "$_sig" > "$STATE_DIR/last_sig"
_log_hist=1
if [ "$_src" = "service_loop" ] && [ "$_sig" = "$_prev_sig" ]; then _log_hist=0; fi
if [ "$_log_hist" = "1" ]; then
    _h_line="{\"ts\":\"$(c_json_esc "$_ts")\",\"src\":\"$(c_json_esc "$_src")\",\"mcs_connected\":$_MCS_CONN,\"gcm_alive\":$_GCM_ALIVE,\"dyn_receivers\":$_dyn_recv,\"restric\":\"$(c_json_esc "$_j_restric")\",\"issues\":[$_issues],\"fixed\":0}"
    c_history_append "$_h_line"
fi
