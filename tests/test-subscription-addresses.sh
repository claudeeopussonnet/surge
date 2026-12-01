#!/usr/bin/env bash
# Ensure subscription formats reuse a single address probe with bounded transfers.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export VLESS_TEST_CFG="$TMP"
source "$ROOT/vless-server.sh"
_log() { :; }
get_sub_uuid() { printf '%s\n' fixture; }
curl() {
    [[ "$*" == *'--connect-timeout 3 --max-time 5'* ]] || return 1
    printf '%s\n' "$1" >>"$TMP/curl"
    case "$1" in
        -4) printf '%s\n' 192.0.2.15 ;;
        -6) printf '%s\n' 2001:db8::15 ;;
        *) return 1 ;;
    esac
}
gen_v2ray_sub() { printf '%s\n' "$1"; }
gen_clash_sub() { printf '%s\n' "$1"; }
gen_surge_sub() { printf '%s\n' "$1"; }
generate_sub_files
diff -u <(printf '%s\n' -4 -6) "$TMP/curl"
for file in base64 clash.yaml surge.conf; do
    grep -Fxq '192.0.2.15|2001:db8::15' "$CFG/subscription/fixture/$file"
done
get_ipv4 first
get_ipv4 again
[[ "$first" == 192.0.2.15 && "$again" == "$first" ]]
[[ "$(grep -xc -- -4 "$TMP/curl")" == 2 ]]
printf '%s\n' 'ok - one address lookup per family across subscription formats and cache reuse in the calling shell'
