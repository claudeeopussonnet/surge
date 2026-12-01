#!/usr/bin/env bash
# Temporary fixtures and simulated nftables/firewall commands.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
source <(sed '/^# ============== 入口 ==============/,$d' "$ROOT/nft.sh")
CONF_DIR="$TMP"
CONF_FILE="$TMP/forward.conf"
BACKUP_DIR="$TMP/backups"
LOG_FILE="$TMP/forward.log"
mkdir "$BACKUP_DIR"
get_local_ip() { printf '%s\n' 192.0.2.1; }
MODE=ok
nft() {
    case "$*" in
        "list table ip $TABLE_NAME") cat "$TMP/live" ;;
        "-c -f "*)
            [[ "$MODE" != invalid ]] && grep -qx "delete table ip $TABLE_NAME" "$3"
            ;;
        "-f "*)
            [[ "$MODE" != reject ]] || return 1
            sed '/^delete table /d' "$2" >"$TMP/live"
            ;;
        *) printf 'unexpected nft command: %s\n' "$*" >&2; exit 1 ;;
    esac
}
mv() {
    if [[ "$MODE" == persist_fail && "${*: -1}" == "$CONF_FILE" ]]; then return 1; fi
    command mv "$@"
}
RULES=('40000|192.0.2.2|443')
write_conf_file "$CONF_FILE"
cp "$CONF_FILE" "$TMP/old"
# Use a different live snapshot to ensure a disk failure restores what was running.
sed 's/192\.0\.2\.2/192.0.2.8/g' "$TMP/old" >"$TMP/live"
cp "$TMP/live" "$TMP/old-live"

RULES+=('40001|192.0.2.3|8443')
for MODE in invalid reject persist_fail; do
    if reload_rules update >"$TMP/output" 2>&1; then exit 1; fi
    cmp "$CONF_FILE" "$TMP/old"
    cmp "$TMP/live" "$TMP/old-live"
done
MODE=ok
reload_rules update
cmp "$CONF_FILE" "$TMP/live"
grep -q 'tcp dport 40001 dnat to 192.0.2.3:8443' "$CONF_FILE"
printf '%s\n' 'ok - atomic nft replacement preserves old live and persistent rules on failure'

firewall_close_port() { printf '%s %s\n' "$1" "$2" >>"$TMP/firewall"; }
MODE=reject
if do_clear_all >"$TMP/output" 2>&1 <<<'y'; then exit 1; fi
[[ ! -f "$TMP/firewall" ]]
MODE=ok
do_clear_all >"$TMP/output" 2>&1 <<<'y'
[[ $(wc -l <"$TMP/firewall") == 2 ]]
if grep -q 'dnat to' "$CONF_FILE"; then exit 1; fi
printf '%s\n' 'ok - clear removes firewall allowances only after nft rules commit'

systemctl() { return 1; }
ufw() {
    if [[ "$1" == status ]]; then printf '%s\n' 'Status: active'; else return 1; fi
}
if firewall_open_port 40000 192.0.2.2 443 >"$TMP/output" 2>&1; then exit 1; fi
grep -q 'UFW 放行端口 40000 失败' "$TMP/output"
printf '%s\n' 'ok - UFW failures are reported to the caller'
