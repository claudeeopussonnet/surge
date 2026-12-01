#!/usr/bin/env bash
# Only render configuration and use mocked services. A real Xray may validate the candidate.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export VLESS_TEST_CFG="$TMP"
source "$ROOT/vless-server.sh"
_log() { :; }
_listen_addr() { printf '%s\n' 127.0.0.1; }
mkdir() {
    [[ "$*" != '-p /var/log/xray' ]] || return 0
    command mkdir "$@"
}
FAIL_VALIDATE=false
xray() {
    [[ "$*" == "run -test -c $4" && "$4" != "$CFG/config.json" && "$FAIL_VALIDATE" == false ]] || return 1
    if [[ -n "${VLESS_TEST_XRAY_BIN:-}" ]]; then
        jq --arg dir "$TMP" '.log.access = ($dir + "/access.log") |
            .log.error = ($dir + "/error.log")' "$4" >"$TMP/validate.json" || return 1
        "$VLESS_TEST_XRAY_BIN" run -test -c "$TMP/validate.json"
    else
        jq -e '.inbounds | length == 3' "$4" >/dev/null
    fi
}
fixture() {
    jq -n '{xray:{vless:[
        {port:41000, security_mode:"encryption", uuid:"fb5799d7-58c0-48f6-bf15-ba094ad347b7",
         users:[{name:"default", uuid:"fb5799d7-58c0-48f6-bf15-ba094ad347b7", enabled:true}]},
        {port:41001, security_mode:"encryption", uuid:"9afafed1-e3a0-467a-a57b-1c7145ccf623",
         users:[{name:"default", uuid:"9afafed1-e3a0-467a-a57b-1c7145ccf623", enabled:false}]}
    ]}, singbox:{}}' >"$DB_FILE"
}
fixture
cp "$DB_FILE" "$TMP/expected-db"
generate_xray_config
cmp "$DB_FILE" "$TMP/expected-db"
jq -e '([.inbounds[].tag] == ["api", "vless-41000", "vless-41001"]) and
    (.inbounds[1].settings.clients[0].email == "default@vless") and
    (.inbounds[2].settings.clients == [])' "$CFG/config.json" >/dev/null
cp "$CFG/config.json" "$TMP/old-config"

_db_apply '.xray.vless[1] |= del(.port)'
if generate_xray_config; then exit 1; fi
cmp "$CFG/config.json" "$TMP/old-config"
fixture
FAIL_VALIDATE=true
if generate_xray_config; then exit 1; fi
cmp "$CFG/config.json" "$TMP/old-config"
FAIL_VALIDATE=false

RUNNING=true
FAIL_HEALTH=true
svc() {
    case "$1 $2" in
        'status vless-reality') [[ "$RUNNING" == true ]] ;;
        'restart vless-reality') printf '%s\n' restart >>"$TMP/restarts"; RUNNING=true ;;
        *) return 1 ;;
    esac
}
_wait_for_xray_ready() {
    if [[ "$FAIL_HEALTH" == true ]]; then FAIL_HEALTH=false; return 1; fi
    [[ "$RUNNING" == true ]]
}
_db_apply '.xray.vless[0].port = 41002'
if rebuild_and_reload_xray silent; then exit 1; fi
cmp "$CFG/config.json" "$TMP/old-config"
[[ $(wc -l <"$TMP/restarts") == 2 ]]
RUNNING=false
rebuild_and_reload_xray silent
jq -e '.inbounds[1].port == 41002' "$CFG/config.json" >/dev/null
[[ $(wc -l <"$TMP/restarts") == 2 ]]
printf '%s\n' 'ok - multi-port candidates, failed builds/checks, listener failure rollback and stopped service'
