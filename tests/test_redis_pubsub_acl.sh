#!/bin/bash
# SEC-W7A-02: önbellek Redis kullanıcısı (redis_<sname>, +@all -@dangerous) PUBSUB CHANNELS/NUMSUB ile
# başka alanın kanal adını/abone sayısını görüyordu. '-pubsub|<alt komut>' söz dizimi Redis >= 7.0'dır;
# 6.x'te ACL dosyası söz dizimi hatasıyla Redis'in açılmasını engelleyebilir → yalnız ölçülmüş major >= 7
# iken eklenir; eski/ölçülemeyen sürümde satıra DOKUNULMAZ ve operatör uyarılır.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pubsubacl.XXXXXX")"
export WEB_ROOT="${WORK}/www"
export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"

LEGACY='user redis_a_test on >AppPass ~a_test:* resetchannels &a_test:* +@all -@dangerous -@scripting +INFO -CONFIG -DEBUG -KEYS -SCAN -RANDOMKEY -FLUSHALL -FLUSHDB -SHUTDOWN'
NEW='user redis_a_test on >AppPass ~a_test:* resetchannels &a_test:* +@all -@dangerous -pubsub|channels -pubsub|numsub -pubsub|numpat -pubsub|shardchannels -pubsub|shardnumsub -@scripting +INFO -CONFIG -DEBUG -KEYS -SCAN -RANDOMKEY -FLUSHALL -FLUSHDB -SHUTDOWN'

echo "== 1) _redis_pubsub_acl_mode: yalnız ölçülmüş major >= 7 =="
assert_eq "$(_redis_pubsub_acl_mode 7)" "supported" "7 -> supported"
assert_eq "$(_redis_pubsub_acl_mode 8)" "supported" "8 -> supported"
assert_eq "$(_redis_pubsub_acl_mode 12)" "supported" "12 -> supported"
assert_eq "$(_redis_pubsub_acl_mode 6)" "unsupported" "6 -> unsupported"
assert_eq "$(_redis_pubsub_acl_mode 0)" "unsupported" "0 -> unsupported"
assert_eq "$(_redis_pubsub_acl_mode '')" "unknown" "boş (ölçülemedi) -> unknown"
assert_eq "$(_redis_pubsub_acl_mode 'x7')" "unknown" "sayı değil -> unknown"
assert_eq "$(_redis_pubsub_acl_mode '7;')" "unknown" "oynanmış değer -> unknown"

echo "== 2) satır üretici: TAM satır =="
assert_eq "$(_domain_build_redis_acl_line redis_a_test AppPass a_test -@scripting supported supported)" "$NEW" "kanal+pubsub supported: TAM satır"
for st in unsupported unknown '' garip; do
    assert_eq "$(_domain_build_redis_acl_line redis_a_test AppPass a_test -@scripting supported "$st")" "$LEGACY" "pubsub '${st:-boş}': satır DEĞİŞMEDİ"
done
assert_eq "$(_domain_build_redis_acl_line redis_a_test AppPass a_test -@scripting supported)" "$LEGACY" "6. argüman yok: satır DEĞİŞMEDİ"
line="$(_domain_build_redis_acl_line redis_a_test AppPass a_test -@scripting supported supported)"
for sub in channels numsub numpat shardchannels shardnumsub; do
    assert_contains "$line" " -pubsub|${sub} " "satırda -pubsub|${sub}"
done
assert_not_contains "$line" "+pubsub" "pubsub yeniden AÇILMADI"
assert_not_contains "$line" "+@pubsub" "+@pubsub yok"
assert_eq "$(printf '%s' "$line" | tr -cd '\n' | wc -c | tr -d ' ')" "0" "TEK satır"
tail_part="${line#*-@dangerous }"
assert_eq "${tail_part%% -@scripting*}" "-pubsub|channels -pubsub|numsub -pubsub|numpat -pubsub|shardchannels -pubsub|shardnumsub" "alt komut kısıtları +@all'dan SONRA (sıra korunur)"
assert_eq "$(_domain_build_redis_acl_line redis_a_test AppPass a_test -@scripting unsupported supported)" \
    "user redis_a_test on >AppPass ~a_test:* +@all -@dangerous -pubsub|channels -pubsub|numsub -pubsub|numpat -pubsub|shardchannels -pubsub|shardnumsub -@scripting +INFO -CONFIG -DEBUG -KEYS -SCAN -RANDOMKEY -FLUSHALL -FLUSHDB -SHUTDOWN" \
    "saf üretici: alt komut kısıtı kanal ACL'inden bağımsız, yalnız 6. argümana bağlı"

echo "== 3) _domain_redis_pubsub_status: durum stdout, uyarı stderr =="
ERRF="${WORK}/err.txt"
out="$(_domain_redis_pubsub_status 7 supported 2>"$ERRF")"
assert_eq "$out" "supported" "7: supported"
assert_eq "$(wc -c < "$ERRF" | tr -d ' ')" "0" "7: uyarı YOK"
out="$(_domain_redis_pubsub_status 6 supported 2>"$ERRF")"
assert_eq "$out" "unsupported" "6.2-6.x: unsupported"
assert_contains "$(cat "$ERRF")" "PUBSUB" "6.x: operatör UYARILDI"
out="$(_domain_redis_pubsub_status '' supported 2>"$ERRF")"
assert_eq "$out" "unknown" "ölçülemedi: unknown"
assert_contains "$(cat "$ERRF")" "PUBSUB" "ölçülemedi: operatör UYARILDI"
out="$(_domain_redis_pubsub_status 6 unsupported 2>"$ERRF")"
assert_eq "$out" "unsupported" "6.0: unsupported"
assert_eq "$(wc -c < "$ERRF" | tr -d ' ')" "0" "kanal ACL'i zaten yok: ikinci uyarı YOK (tek uyarı kanal tarafında)"

echo "== 4) kablolama: 'domain add' ve 'domain repair' 6. argümanı geçirir =="
text="$(<"${REPO_ROOT}/lib/domain.sh")"
n=0; rest="$text"
# shellcheck disable=SC2016
needle='_domain_build_redis_acl_line "$redis_user" "$redis_pass" "$sname" "$scripting_flag" "$channel_status" "$pubsub_status")'
while [[ "$rest" == *"$needle"* ]]; do n=$((n + 1)); rest="${rest#*"$needle"}"; done
assert_eq "$n" "2" "iki çağrı yeri de pubsub_status geçirir"
n=0; rest="$text"
# shellcheck disable=SC2016
needle='pubsub_status=$(_domain_redis_pubsub_status "$redis_major" "$channel_status")'
while [[ "$rest" == *"$needle"* ]]; do n=$((n + 1)); rest="${rest#*"$needle"}"; done
assert_eq "$n" "2" "iki çağrı yeri de durumu ölçülen major'dan türetir"

command rm -rf "$WORK"
test_summary
