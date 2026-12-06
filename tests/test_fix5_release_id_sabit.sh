#!/bin/bash
# fix5 karar 1 (GUV3-01): release kimliği deseni TEK kaynak (lib/core.sh). domain.sh ve deploy.sh tanım taşımaz;
# desen deploy'un ürettiği kimlikleri kabul etmezse ya da ikinci bir tanım çıkarsa KIRMIZI.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5relid.XXXXXX")"
export WEB_ROOT="${WORK}/www"; export SRVCTL_STATE_DIR="${WORK}/state"
mkdir -p "$WEB_ROOT" "$SRVCTL_STATE_DIR"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/domain.sh"
DOMAIN_RE="${_DEPLOY_RELEASE_ID_RE:-}"
assert_eq "$([[ -n "$DOMAIN_RE" ]] && echo var || echo yok)" "var" "domain.sh yüklüyken desen tanımlı (deploy.sh yüklü değil)"

echo "== tanım yalnız core.sh'ta =="
for f in core domain deploy; do
    n="$(grep -c '^[^#]*readonly _DEPLOY_RELEASE_ID_RE=' "${REPO_ROOT}/lib/${f}.sh")"
    if [[ "$f" == core ]]; then assert_eq "$n" "1" "core.sh'ta tam bir tanım"
    else assert_eq "$n" "0" "${f}.sh'ta tanım satırı yok"; fi
done
assert_eq "$(grep -c '_DEPLOY_RELEASE_ID_RE' "${REPO_ROOT}/lib/domain.sh")" "1" "domain.sh yalnız kullanır (1 geçiş)"

# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"
assert_eq "${_DEPLOY_RELEASE_ID_RE}" "$DOMAIN_RE" "iki dosya da yüklüyken desen aynı"

echo "== deploy'un ürettiği kimlikler desene uyar =="
for _ in 1 2 3 4 5; do
    id="$(date +%Y%m%d_%H%M%S)_$(_deploy_rand_suffix)"
    [[ "$id" =~ $_DEPLOY_RELEASE_ID_RE ]]; assert_eq "$?" "0" "üretilen kimlik uyar: ${id}"
done
for id in 20261129_235351_058423 20261130_101500; do
    [[ "$id" =~ $_DEPLOY_RELEASE_ID_RE ]]; assert_eq "$?" "0" "kabul: ${id}"
done
for id in "" x 2026_1 20261129_235351_05842 20261129_235351_05842g 20261129_235351_ABCDEF 20261129_235351_058423x ../20261129_235351 "20261129_235351
x"; do
    [[ "$id" =~ $_DEPLOY_RELEASE_ID_RE ]]; assert_eq "$?" "1" "red: '${id//$'\n'/\\n}'"
done

command rm -rf "$WORK"
test_summary
