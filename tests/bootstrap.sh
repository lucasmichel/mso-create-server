#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

tmp="$(mktemp -d)"
trap 'rm -f -- "$tmp/policy-rc.d" "$tmp/library"; rmdir -- "$tmp"' EXIT

# Carrega o mesmo instalador de política apontando para um arquivo de teste.
sed 's|^readonly policy_rc=.*|readonly policy_rc="$tmp/policy-rc.d"|' ambientes/lib.sh > "$tmp/library"
# shellcheck source=/dev/null
source "$tmp/library"

check_policy() {
  local status=0
  "$policy_rc" docker.service start || status=$?
  [[ "$status" == 101 ]]
  "$policy_rc" ssh.service restart
}

ambiente_with_policy check_policy
[[ ! -e "$policy_rc" ]]
ambiente_policy > "$policy_rc"
ambiente_with_policy check_policy
[[ ! -e "$policy_rc" ]]

# Capture a falha sem usar o instalador como condição de um if.
set +e
ambiente_with_policy bash -c 'exit 42'
status=$?
set -e
[[ "$status" == 42 && ! -e "$policy_rc" ]]

printf '#!/bin/sh\nexit 0\n' > "$policy_rc"
set +e
(ambiente_with_policy true)
status=$?
set -e
[[ "$status" == 1 && "$(cat "$policy_rc")" == $'#!/bin/sh\nexit 0' ]]

ambiente_preflight() { [[ "$1" == hml ]]; }
(ambiente_begin hml --check; exit 99)

for script in desenvolvimento.sh homologacao.sh producao.sh verificar.sh manutencao.sh; do
  bash "$script" --help >/dev/null
  if bash "$script" --opcao-invalida >/dev/null 2>&1; then
    exit 1
  fi
done

PYTHONDONTWRITEBYTECODE=1 python3 tests/maintenance.py
systemd-analyze verify manutencao/mso-maintenance.timer manutencao/mso-maintenance.service manutencao/mso-maintenance-postboot.service
calendar="$(systemd-analyze calendar --base-time='2026-12-25 12:00:00 UTC' --iterations=2 \
  'Sat *-*-* 00:00:00 America/Recife')"
printf '%s\n' "$calendar"
grep -q '2026-12-26 03:00:00 UTC' <<< "$calendar"
grep -q '2027-01-02 03:00:00 UTC' <<< "$calendar"
