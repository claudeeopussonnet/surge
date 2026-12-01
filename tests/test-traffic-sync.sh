#!/usr/bin/env bash
# Simulate both Stats APIs and database failures in a temporary state directory.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export VLESS_TEST_CFG="$TMP"
source "$ROOT/vless-server.sh"
_log() { :; }
check_daily_report() { :; }
check_monthly_traffic_reset() { :; }
_pgrep() { [[ "$CORES_RUNNING" == true ]]; }
singbox_stats_available() { :; }
CORES_RUNNING=true
QUERY_FAIL=false
xray_api_query() {
    printf 'xray %s\n' "$2" >>"$TMP/queries"
    [[ "$QUERY_FAIL" == false ]] || return 1
    printf '%s\n' '{"stat":[
        {"name":"user>>>alpha@vless>>>traffic>>>uplink","value":"10"},
        {"name":"inbound>>>vless>>>traffic>>>uplink","value":"999"},
        {"Name":"user>>>alpha@vless>>>traffic>>>downlink","Value":20}
    ]}'
}
singbox_api_query() {
    printf 'singbox %s\n' "$2" >>"$TMP/queries"
    printf '%s\n' 'user>>>hy2-alpha>>>traffic>>>uplink 42'
}
mv() {
    if [[ "$FAIL_WRITE" == true && "${*: -1}" == "$DB_FILE" ]]; then return 1; fi
    command mv "$@"
}
jq -n '{xray:{vless:[{users:[{name:"alpha", used:1}]},{users:[{name:"alpha", used:2}]}]},
    singbox:{hy2:{users:[{name:"alpha", used:3}]}}}' >"$DB_FILE"
FAIL_WRITE=true
if sync_all_user_traffic >"$TMP/output" 2>&1; then exit 1; fi
grep -q '待重试批次' "$TMP/output"
batch_dirs=("$CFG"/.traffic-pending.*)
[[ -s "${batch_dirs[0]}/xray" && -s "${batch_dirs[0]}/singbox" ]]
jq -e '.xray.vless[0].users[0].used == 1' "$DB_FILE" >/dev/null
cp -r "${batch_dirs[0]}" "$TMP/copy"

FAIL_WRITE=false
CORES_RUNNING=false
sync_all_user_traffic
jq -e '(.xray.vless | map(.users[0].used)) == [31,32] and
    .singbox.hy2.users[0].used == 45 and
    .meta.last_traffic_sync_status == "ok" and .meta.last_traffic_sync_updates == 2' "$DB_FILE" >/dev/null
[[ ! -d "${batch_dirs[0]}" ]]
mv "$TMP/copy" "${batch_dirs[0]}"
sync_all_user_traffic
jq -e '.xray.vless[0].users[0].used == 31 and .singbox.hy2.users[0].used == 45 and
    .meta.last_traffic_sync_updates == 0' "$DB_FILE" >/dev/null
diff -u <(printf '%s\n' 'xray true' 'singbox true') "$TMP/queries"

CORES_RUNNING=true
QUERY_FAIL=true
if sync_all_user_traffic >"$TMP/output" 2>&1; then exit 1; fi
jq -e '.xray.vless[0].users[0].used == 31 and .singbox.hy2.users[0].used == 87 and
    .meta.last_traffic_sync_status == "query_error" and .meta.last_traffic_sync_updates == 1' "$DB_FILE" >/dev/null
printf '%s\n' 'ok - batched usage, retry after failed writes, idempotent replay and partial API failure'

CORES_RUNNING=false
RELOAD_FAIL=true
rebuild_and_reload_xray() { [[ "$RELOAD_FAIL" == false ]]; }
tg_send_over_quota() { printf '%s\n' "$1" >>"$TMP/quota-notice"; }
_db_apply '.xray.vless[].users[0] |= . + {quota:20, enabled:true}'
if sync_all_user_traffic >"$TMP/output" 2>&1; then exit 1; fi
jq -e '.meta.last_traffic_sync_status == "quota_error" and
    all(.xray.vless[].users[0]; .enabled == false and .quota_reload_pending)' "$DB_FILE" >/dev/null
[[ ! -e "$TMP/quota-notice" ]]
RELOAD_FAIL=false
sync_all_user_traffic
jq -e 'all(.xray.vless[].users[0]; .enabled == false and
    .quota_exceeded_notified and .quota_reload_pending == false)' "$DB_FILE" >/dev/null
grep -qx alpha "$TMP/quota-notice"
printf '%s\n' 'ok - quota notices wait for a successful configuration update and failed updates are retried'
