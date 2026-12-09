#!/system/bin/sh
# ColorOS-FCM options.
# Usage: opts.sh list | set <night|conn|bgops|freezer> <on|off> | watch <30|60|120>
# Turning night or freezer off restores the value saved before the module
# changed it.

export MODDIR="${MODDIR:-$(cd "$(dirname "$0")/.." && pwd)}"
. "$MODDIR/lib/core.sh" || exit 1
mkdir -p "$CONFIG_DIR" "$STATE_DIR" 2>/dev/null

_show() { c_opt "$1" && echo "$1=on" || echo "$1=off"; }

case "${1:-list}" in
    list)
        for o in night conn bgops freezer; do _show "$o"; done
        echo "watch=$(c_watch_interval)"
        ;;
    set)
        case "${2:-}" in night|conn|bgops|freezer) ;; *) echo "unknown option: ${2:-}"; exit 1 ;; esac
        case "${3:-}" in on|off) ;; *) echo "value must be on or off"; exit 1 ;; esac
        echo "$3" > "$CONFIG_DIR/opt_$2"
        if c_identity_guard >/dev/null 2>&1; then
            case "$2:$3" in
                night:on)    c_deepsleep_off && echo "睡眠待機最適化をオフにしました" ;;
                night:off)   [ -f "$DS_ORIG" ] && c_deepsleep_restore && echo "睡眠待機最適化を元の値 ($(c_deepsleep_state)) に戻しました" ;;
                freezer:on)  c_freezer_disable && echo "キャッシュ済みアプリの一時停止を無効化（再起動後に反映）" ;;
                freezer:off) [ -f "$FZ_ORIG" ] && c_freezer_restore && echo "フリーザー設定を元の値に戻しました（再起動後に反映）" ;;
            esac
        fi
        _show "$2"
        ;;
    watch)
        case "${2:-}" in 30|60|120) echo "$2" > "$CONFIG_DIR/watch_interval"; echo "watch=$2（service.sh の再起動で反映: sh service.sh --stop の後に service.sh）" ;;
            *) echo "watch must be 30, 60 or 120"; exit 1 ;; esac
        ;;
    *) echo "usage: opts.sh list | set <night|conn|bgops|freezer> <on|off> | watch <30|60|120>"; exit 1 ;;
esac
exit 0
