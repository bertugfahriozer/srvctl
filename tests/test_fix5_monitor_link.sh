#!/bin/bash
# fix5 GUV3-02: 'monitor domains' (kök) bağlantı sayısı için günlüğü kök-yalnız ağaçtan
# (SRVCTL_DOMAIN_LOG_ROOT/<alan>/access.log) okur; kiracının logs/ yolunu açmaz.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix5mondom.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
export WEB_ROOT="${WORK}/www"
export SRVCTL_DOMAIN_LOG_ROOT="${WORK}/vlog"
mkdir -p "$WEB_ROOT" "$SRVCTL_DOMAIN_LOG_ROOT"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/monitor.sh"

TAILLOG="${WORK}/tail.log"
: > "$TAILLOG"
# shellcheck disable=SC2329
tail() { printf '%s\n' "$*" >> "$TAILLOG"; command tail "$@"; }

mkdir -p "${WEB_ROOT}/d1.test/logs" "${SRVCTL_DOMAIN_LOG_ROOT}/d1.test"
printf 'kiraci\n' > "${WEB_ROOT}/d1.test/logs/access.log"
printf 'kok\n' > "${SRVCTL_DOMAIN_LOG_ROOT}/d1.test/access.log"

_monitor_domains > "${WORK}/.cikti" 2>&1
assert_contains "$(cat "$TAILLOG")" "${SRVCTL_DOMAIN_LOG_ROOT}/d1.test/access.log" "kök günlüğü yeni kök-yalnız yoldan okunur"
assert_not_contains "$(cat "$TAILLOG")" "d1.test/logs/" "kiracı logs/ yolu açılmaz"

command rm -rf "$WORK"
test_summary
