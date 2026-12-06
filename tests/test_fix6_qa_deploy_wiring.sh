#!/bin/bash
# shellcheck disable=SC2016
# fix6 QA boşluğu: deploy tanı okumalarının çağıranları web kullanıcısını işlevlere iletir.
# Eksik iletilirse _deploy_privdrop boş kullanıcıda fail-closed olur ve tanı/uyarı sessizce kapanır;
# işlev testleri işlevi doğrudan çağırdığından bu bağlantıyı görmez.
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SRVCTL_RATE_PROFILES="${REPO_ROOT}/conf/rate-profiles.conf"
export SRVCTL_RESOURCE_PROFILES="${REPO_ROOT}/conf/resource-profiles.conf"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/fix6qawire.XXXXXX")"
export WEB_ROOT="${WORK}/www"
mkdir -p "$WEB_ROOT"
# shellcheck disable=SC1091
source "${REPO_ROOT}/tests/lib.sh"
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/core.sh"
# shellcheck disable=SC2329
log_action() { :; }
# shellcheck disable=SC2329
id() { return 0; }
# shellcheck disable=SC1091
source "${REPO_ROOT}/lib/deploy.sh"

install_body="$(declare -f _deploy_composer_install)"
run_body="$(declare -f _deploy_run)"

assert_contains "$install_body" '_deploy_composer_php_constraint "${release_dir}/composer.json" "$web_user"' "composer_install: PHP kısıtı okuması web kullanıcısıyla çağrılır"
assert_contains "$install_body" '_deploy_privdrop "$web_user" grep -q "could not be resolved' "composer_install: günlük grep'i web kullanıcısı kimliğiyle"
assert_contains "$run_body" '_deploy_symfony_detect_poisoned_shared_var "$shared_dir" "$web_user"' "_deploy_run: zehirli shared/var taraması web kullanıcısıyla çağrılır"
assert_contains "$run_body" '_deploy_env_check_duplicates "${shared_dir}/.env" "$web_user"' "_deploy_run: yinelenmiş anahtar tanısı web kullanıcısıyla çağrılır"

command rm -rf "$WORK"
test_summary
