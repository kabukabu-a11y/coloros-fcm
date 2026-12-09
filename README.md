# ColorOS-FCM

![banner](banner.jpg)


**FCM push guardian for Chinese ColorOS** — a Shizuku / Shevery ADB module. Shell-only: it runs as the ADB shell identity (uid 2000) — or as uid 0 when Shizuku itself runs in root mode on a rooted device — and refuses any other uid.

Chinese ColorOS kills Google push through four main routes. This module guards all of them with a detect → fix → verify cycle:

1. **Stopped state** — an app marked "stopped" receives no broadcasts, and if GMS itself is stopped the whole FCM chain dies → cleared with `cmd package unstop`, then re-read to verify
2. **GMS wakelock restriction** — ColorOS blocks GMS from holding wakelocks via the secure setting `google_restric_info` → set to `0` (restriction off)
3. **Doze battery optimization** — GMS and the guarded apps are kept on the deviceidle whitelist
4. **App standby bucket demotion** (v0.1.5+) — demoted apps get their jobs and alarms deferred → targets are pinned to the `active` bucket (`am set-standby-bucket`); apps showing `exempted` (5, e.g. via the Doze whitelist) are already above `active` and are left alone (v0.1.6)

After a fix, a GCM heartbeat broadcast (MCS_HEARTBEAT) wakes the push chain.

## Requirements

- Shevery (or Shizuku-Next) activated via **wireless debugging / ADB**, or started in **root mode** on a rooted device (uid 2000 or uid 0; other uids are refused)
- Module settings: **Access mode = Full access** and **Allow background actions** on (needed for the service.sh auto-guard; Safe mode blocks it by design)
- `unstop` needs Android 13+ (`cmd package`); ColorOS 16/17 qualify

## Installation

1. Download `ColorOS-FCM-0.3.0.zip from Releases`
2. Shevery → Modules → Install from ZIP
3. Apply the Access mode settings above, then run the module card's Action once

## Usage

- **Action button** = check → fix → post-verify (results are shown in a dialog and saved to `state/last-check.json`)
- **WebUI** = shows MCS connection, GcmService and receiver diagnostics, app notification/background status, heartbeat result codes and recent history; on managers that provide a shell bridge, re-check / fix / heartbeat actions also work
- **Auto-guard (service.sh)**: initial recovery plus a 15-minute patrol by default; limited to 3 intervention rounds per package per boot with a 30-minute cooldown. Stop the loop with `sh <MODDIR>/service.sh --stop`.
- **Command line** (from any Shizuku shell):

```
sh <MODDIR>/lib/check.sh            # read-only check (one-line JSON at the end)
sh <MODDIR>/lib/fix.sh              # unstop + lift restriction + whitelist + heartbeat
sh <MODDIR>/lib/fix.sh --hb-only    # send the 3 heartbeat broadcasts and record result codes
sh <MODDIR>/lib/watch.sh 90 15 4    # watch 90s / 15s interval / heartbeat every 4 rounds
sh <MODDIR>/service.sh --stop       # stop the background periodic patrol
sh <MODDIR>/lib/targets.sh list|add <pkg>|remove <pkg>|reset
sh <MODDIR>/lib/links.sh appdetails <pkg>|battery|gcmdiag|bootid
sh <MODDIR>/lib/scan.sh             # FCM apps on the device
sh <MODDIR>/lib/opts.sh list | set <night|conn|bgops|freezer> <on|off> | watch <30|60|120>
sh <MODDIR>/lib/report.sh           # save a diagnostic report to state/
```

Only GMS is guarded by default. Add apps such as Telegram with `targets.sh add org.telegram.messenger` (GMS is always guarded and cannot be removed).

## Limitations

- Tested on: OPPO Find X9 Ultra (China version)
- Within shell privileges this is a *guardian*: it repairs state after the system breaks it. It cannot hook and disable Hans freezing or `com.oplus.battery` behavior itself — that is what the Root + LSPosed **FCMFix ColorOS** does (preventive). This module is for devices without (or not wanting) root
- Writes are standard shell commands only, with a budget of 16 commands per fix run
- Problems where FCM servers themselves are unreachable (DNS pollution, blocked ports 5228–5230) are out of scope

## Layout

```
module.prop        # id=coloros_fcm
action.sh          # Action: check -> fix -> verify
service.sh         # initial guard + periodic patrol (bounded per-boot ledger)
lib/core.sh        # shared library: identity guard, probes, unstop, heartbeat, budget, ColorOS specifics
lib/check.sh       # read-only check -> human report + JSON (saved to state/)
lib/fix.sh         # fixes (each write verified read-only afterwards)
lib/watch.sh       # timed watch loop
lib/targets.sh     # guardian target list (config/targets.txt)
lib/links.sh       # settings deep links (app details / battery optimization)
webui/index.html   # offline single-file WebUI
config/targets.txt # extra guarded packages
```

## Credits

Module format and the "guardian" design follow Berry-FCM (a shell port of OriginOS FCM Guardian). This implementation is original code. MIT License.

---

# ColorOS-FCM（日本語）

**中国版 ColorOS 向け FCM プッシュ守護モジュール** —— Shizuku / Shevery の ADB モジュール形式。純 shell のみ（ADB の shell uid 2000 で動作。Shizuku が root モードで動いている場合は uid 0 でも可。それ以外の uid は拒否）。

中国版 ColorOS が Google プッシュを止める経路は主に4つ。本モジュールはその全部を「検出 → 修復 → 再確認」で守る：

1. **stopped 化**：システムに「已停止」にされたアプリは放送を受け取れず、GMS 本体が stopped になると FCM 経路全体が死ぬ → `cmd package unstop` で解除し、書き込み後に再読して確認
2. **GMS WakeLock 制限**：ColorOS は secure 設定 `google_restric_info` で GMS の WakeLock 保持を阻む → `0` にして制限オフ（ColorOS 固有の既知設定）
3. **Doze の電池最適化**：GMS と対象アプリを deviceidle ホワイトリストに維持
4. **スタンバイバケットの降格**（v0.1.5〜）：降格されるとジョブやアラームが先送りされる → 対象を `active` バケットに固定（`am set-standby-bucket`）。`exempted`（5、ホワイトリスト等で免除）のアプリは active より上の状態なので対象外（v0.1.6）

修復時には GCM ハートビート放送（MCS_HEARTBEAT）でプッシュ経路を叩き起こす。

## 要件

- Shevery（または Shizuku-Next）を**無線デバッグ / ADB** で有効化（uid 2000 が前提。root 化端末で Shizuku を root モードで起動している場合は uid 0 でも可）
- モジュール設定：**Access mode = Full access**、**Allow background actions** オン（service.sh の自動守護に必要。Safe モードでは設計上ブロックされる）
- `unstop` は Android 13+ の `cmd package` が必要（ColorOS 16/17 は充足）

## インストール

1. Releases の `ColorOS-FCM-0.3.0.zip` をダウンロード
2. Shevery → Modules → Install from ZIP で入れる
3. 上記の Access mode 設定をして、モジュールカードの Action を一度実行

## 使い方

- **Action ボタン** = 診断 → 修復 → 再確認（結果はダイアログと `state/last-check.json` に保存）
- **WebUI** = MCS接続・GcmService・レシーバー、通知/BG状態、heartbeat結果コード、履歴を表示。管理アプリがシェルブリッジを提供する場合は再チェック／一括修復／heartbeat送信も実行可能
- **自動守護（service.sh）**：初回修復後、既定15分ごとに再診断・巡回。各パッケージにつき起動ごと最大3回、修復間隔30分以上の上限付き。停止は `sh <MODDIR>/service.sh --stop`。
- **コマンドライン**（任意の Shizuku シェルから）：

```
sh <MODDIR>/lib/check.sh            # 読み取り専用診断（末尾に JSON）
sh <MODDIR>/lib/fix.sh              # unstop + 制限解除 + whitelist + ハートビート
sh <MODDIR>/lib/fix.sh --hb-only    # 3種heartbeat送信と結果コード記録
sh <MODDIR>/lib/watch.sh 90 15 4    # 90秒監視 / 15秒間隔 / 4ラウンド毎にハートビート
sh <MODDIR>/service.sh --stop       # バックグラウンド巡回を停止
sh <MODDIR>/lib/targets.sh list|add <pkg>|remove <pkg>|reset
sh <MODDIR>/lib/links.sh appdetails <pkg>|battery|gcmdiag|bootid
sh <MODDIR>/lib/scan.sh             # FCM apps on the device
sh <MODDIR>/lib/opts.sh list | set <night|conn|bgops|freezer> <on|off> | watch <30|60|120>
sh <MODDIR>/lib/report.sh           # save a diagnostic report to state/
```

対象は既定で GMS のみ。Telegram 等を守りたい場合は `targets.sh add org.telegram.messenger` のように追加する（GMS は常時対象で削除不可）。

## 限界

- 動作確認済み：OPPO Find X9 Ultra（中国版）
- shell 権限の範囲でできるのは「止められたら直す」守護まで。ColorOS の Hans 凍結や `com.oplus.battery` の挙動そのものをフックで無効化はできない。それができるのは Root + LSPosed の **FCMFix ColorOS**（予防型）。本モジュールは root を持たない／持ちたくない端末向けの対処
- 書き込みは標準 shell コマンドのみ、単回修復のコマンド予算は 16 本（超えたら止まる）
- FCM サーバー自体へ繋がらない問題（DNS 汚染、5228–5230 ポート封鎖など）は対象外

## 構成

```
module.prop        # id=coloros_fcm
action.sh          # Action: check → fix → 再確認
service.sh         # 初回守護 + 周期巡回（boot単位の上限台帳）
lib/core.sh        # 共有ライブラリ：身份ガード、探針、unstop、心拍、予算、ColorOS 固有処理
lib/check.sh       # 読み取り専用診断 → 人向け報告 + JSON（state/ に保存）
lib/fix.sh         # 修復（書き込み後は読み取りで確認）
lib/watch.sh       # 時間制限つき監視ループ
lib/targets.sh     # 守護対象の管理（config/targets.txt）
lib/links.sh       # 設定画面への深リンク（アプリ詳細 / 電池最適化）
webui/index.html   # オフライン単一ファイル WebUI
config/targets.txt # 追加の守護対象
```

## クレジット

モジュール形式と「守護」設計は Berry-FCM（OriginOS FCM Guardian の shell 移植）に倣った。コードは独自実装。MIT License。


## v0.2.0 additions

- **MCS diagnostics:** reports whether GcmService is alive, its PID, the MCS connection state, reconnect schedule and the latest visible connection error.
- **Per-app notification/background checks:** checks `POST_NOTIFICATIONS`, `POST_NOTIFICATION`, `RUN_IN_BACKGROUND` and `RUN_ANY_IN_BACKGROUND`. Notification checks are read-only. (Since v0.3.0 the background app-ops are set to allow for targets while the `bgops` option is on.)
- **Three heartbeat broadcasts:** records the Android broadcast result for MCS_HEARTBEAT, ACTION_HEARTBEAT_NOW and GcmSenderProxy SEND. A `result=0` only means the broadcast completed with that result code; it does **not** prove that Google MCS is connected. The connection state is probed separately.
- **History:** appends checks and repairs to `state/history.jsonl`, retaining at most 60 recent entries. Routine patrol entries are written when the observed state changes; manual checks and repairs are recorded.
- **Periodic patrol:** defaults to every 900 seconds (15 minutes). An optional `config/interval` file sets the interval in seconds (minimum 60; maximum 86400). Automatic repairs are limited to the module's existing safe fixes, at most 3 intervention rounds per target per boot and at least 30 minutes apart. Stop the loop with `sh <MODDIR>/service.sh --stop`.
- **Receiver count:** the dynamic GMS receiver count is a best-effort estimate from `dumpsys activity broadcasts`; unsupported output formats are shown as unavailable, not as zero.

## v0.2.0 の追加機能

- **MCS診断：** GcmServiceの稼働・PID、MCS接続状態、再接続予定、取得できた直近エラーを表示します。
- **アプリごとの通知/BG診断：** `POST_NOTIFICATIONS`、`POST_NOTIFICATION`、`RUN_IN_BACKGROUND`、`RUN_ANY_IN_BACKGROUND` を確認します。通知権限は変更しません（v0.3.0 からは `bgops` オプションがオンの間、対象アプリのバックグラウンド appops を許可にします）。
- **3種heartbeat：** MCS_HEARTBEAT、ACTION_HEARTBEAT_NOW、GcmSenderProxy SENDそれぞれのAndroid broadcast結果コードを記録します。`result=0` はbroadcast処理の結果であり、Google MCSへの接続成功を意味しません。接続状態は別途確認します。
- **履歴：** チェック・修復を `state/history.jsonl` に記録し、直近60件を保持します。定期巡回は状態変化時に記録し、手動チェックと修復は都度記録します。
- **定期巡回：** 既定900秒（15分）ごと。任意の `config/interval` に秒数を書けば変更でき、最短60秒・最長86400秒です。自動修復は既存の安全な修復項目だけに限定し、対象ごとに1ブート最大3回・各修復間30分以上とします。停止は `sh <MODDIR>/service.sh --stop`。
- **レシーバー数：** `dumpsys activity broadcasts` からの動的GMSレシーバー数は推定値です。OSの出力形式が認識できない場合は0件と誤表示せず「取得不可」と表示します。

## v0.3.0 additions

Features shared with [HyperOS-FCM](https://github.com/kabukabu-a11y/hyperos-fcm) v0.2.0 (ideas from HyperOS FCM Fix by dingwen07 and FCM Guard by ReedGAOOO; Xiaomi-only parts such as Aurogon and Greezer are not included), plus ColorOS-specific additions. Original shell code.

- **Night protection** (option `night`, on by default): keeps ColorOS *Sleep standby optimization* (`Settings.Secure deepsleep_switch_state`) at 0, so the battery service does not cut the network overnight. The original value is saved and restored when the option is turned off. The patrol re-applies it if ColorOS switches it back on.
- **FCM connection protection** (option `conn`, off by default): a light watch (30 / 60 / 120 s) sends `GCM_RECONNECT` when GMS has no FCM socket (at most every 5 minutes), and every patrol requests a reconnect.
- **Reconnect kick:** repairs now send `GCM_RECONNECT` plus `GTALK_HEARTBEAT` (and `MCS_HEARTBEAT` to the legacy GSF when installed) before the three heartbeats.
- **Background app-ops** (option `bgops`, on by default): `RUN_IN_BACKGROUND` / `RUN_ANY_IN_BACKGROUND` set to allow for targets when ignored or denied.
- **Cached app freezer** (option `freezer`, off by default): sets `cached_apps_freezer` to disabled (Developer options “Suspend execution for cached apps”); takes effect after a reboot and costs some battery. Restored when turned off.
- **Network check:** resolves `mtalk.google.com` and tries TCP 5228, and shows the GMS FCM socket state, to tell a ColorOS restriction from a network/DNS problem.
- **FCM app finder:** lists user apps with an FCM/GCM receiver or `MESSAGING_EVENT` service; add them in one tap from the WebUI.
- **Report:** `report.sh` (WebUI “レポート保存”) saves device/settings/check/log/history to `state/report-*.txt` (latest 3 kept). Check it before sharing.
- **Shortcut** to the GMS FCM diagnostics screen.

## v0.3.0 の追加機能

HyperOS-FCM v0.2.0 と共通の機能（HyperOS FCM Fix・FCM Guard の考え方を参考、Aurogon や Greezer など小米専用の部分は除外）と、ColorOS 向けの追加。コードは独自。

- **夜間保護**（`night`、既定オン）：ColorOS の「睡眠待機最適化」（`deepsleep_switch_state`）を 0 に保ち、夜間の通信遮断を防ぐ。元の値を保存し、オフで戻す。ColorOS が戻した場合は巡回で再設定
- **接続保護**（`conn`、既定オフ）：30 / 60 / 120 秒ごとに FCM ソケットを見て、無ければ `GCM_RECONNECT`（5分に1回まで）。巡回ごとにも再接続要求
- **再接続キック**：修復時に `GCM_RECONNECT` と GTALK/MCS heartbeat を追加送信
- **バックグラウンド実行の許可**（`bgops`、既定オン）
- **キャッシュ済みアプリの一時停止の無効化**（`freezer`、既定オフ、再起動後に反映、電池消費は増える）
- **経路チェック**：mtalk.google.com の名前解決と 5228 番への接続を確認し、ColorOS の制限かネットワーク側の問題かを切り分け
- **FCM アプリ一覧**（WebUI からワンタップで対象に追加）
- **レポート保存**：端末情報・設定値・診断・ログ・履歴を `state/report-*.txt` に保存（直近3件）。共有前に中身を確認
- GMS の FCM 診断画面へのショートカット

## Data / データの場所

Settings (targets, options) and state (history, last check) are kept in `/data/local/tmp/coloros_fcm`, outside the module folder, so updates keep them and the module manager can replace the module. Delete that folder to reset.

設定（対象アプリ・オプション）と状態（履歴・最後のチェック結果）はモジュールの外の `/data/local/tmp/coloros_fcm` に保存します。更新しても残り、管理アプリがモジュールを入れ替えられます。初期化したいときはこのフォルダを消してください。

Updating from an older version in Shizuku-Next fails with NOT_A_MODULE once; remove the old module folder first: `rm -rf /sdcard/Android/data/moe.shizuku.privileged.api/files/adb_modules/coloros_fcm` / 旧版からの更新が NOT_A_MODULE になる場合は、上のコマンドで旧モジュールのフォルダを消してから入れてください。
