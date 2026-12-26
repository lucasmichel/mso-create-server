#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

tmp="$(mktemp -d)"
trap 'rm -f -- "$tmp/policy-rc.d" "$tmp/library" "$tmp/trusted-file" "$tmp/trusted-link" "$tmp/trusted-expected"; rmdir -- "$tmp/unsafe-dir" "$tmp/source-root/ambientes" "$tmp/source-root/manutencao" "$tmp/source-root" 2>/dev/null || true; rmdir -- "$tmp"' EXIT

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

# A igualdade de bytes não aprova artefato privilegiado com dono ou modo inseguro.
trusted="$tmp/trusted-file"
expected="$tmp/trusted-expected"
printf 'fixture\n' > "$trusted"
cp "$trusted" "$expected"
chmod 0644 "$trusted"
ambiente_existing_protected_matches "$trusted" "$(id -u)" "$(id -g)" cat "$expected"
ambiente_validate_protected_file "$trusted" "$(id -u)" "$(id -g)"
if ambiente_validate_protected_file "$trusted" 0 0; then
  echo 'arquivo com proprietário diferente foi aceito' >&2
  exit 1
fi
chmod 0664 "$trusted"
if ( ambiente_existing_protected_matches "$trusted" "$(id -u)" "$(id -g)" cat "$expected" ); then
  echo 'arquivo de conteúdo idêntico, mas gravável pelo grupo, foi aceito' >&2
  exit 1
fi
[[ "$(cat "$trusted")" == 'fixture' ]]
if ambiente_validate_protected_file "$trusted" "$(id -u)" "$(id -g)"; then
  echo 'arquivo gravável pelo grupo foi aceito' >&2
  exit 1
fi
chmod 0600 "$trusted"
ambiente_validate_protected_file "$trusted" "$(id -u)" "$(id -g)"
ln -s "$trusted" "$tmp/trusted-link"
if ambiente_validate_protected_file "$tmp/trusted-link" "$(id -u)" "$(id -g)"; then
  echo 'link simbólico privilegiado foi aceito' >&2
  exit 1
fi
unsafe_dir="$tmp/unsafe-dir"
mkdir -m 0755 "$unsafe_dir"
ambiente_validate_protected_directory "$unsafe_dir" "$(id -u)" "$(id -g)"
chmod 0777 "$unsafe_dir"
if ambiente_validate_protected_directory "$unsafe_dir" "$(id -u)" "$(id -g)"; then
  echo 'diretório gravável por terceiros foi aceito' >&2
  exit 1
fi
mkdir -m 0755 "$tmp/source-root" "$tmp/source-root/ambientes" "$tmp/source-root/manutencao"
ambiente_validate_protected_directory "$tmp/source-root/ambientes" "$(id -u)" "$(id -g)"
ambiente_validate_protected_directory "$tmp/source-root/manutencao" "$(id -u)" "$(id -g)"
chmod 0777 "$tmp/source-root/ambientes"
if ambiente_validate_protected_directory "$tmp/source-root/ambientes" "$(id -u)" "$(id -g)"; then
  echo 'diretório intermediário de origem gravável por terceiros foi aceito' >&2
  exit 1
fi
ambiente_validate_maintenance_unit_state mso-maintenance.service loaded static
ambiente_validate_maintenance_unit_state mso-maintenance.timer loaded disabled
ambiente_validate_maintenance_unit_state mso-maintenance-postboot.service loaded disabled
ambiente_validate_maintenance_unit_state mso-maintenance.timer not-found not-found
if ambiente_validate_maintenance_unit_state mso-maintenance.service loaded enabled ||
  ambiente_validate_maintenance_unit_state mso-maintenance.timer loaded static ||
  ambiente_validate_maintenance_unit_state mso-maintenance.timer loaded enabled; then
  echo 'unidade de manutenção habilitada ou com estado inesperado foi aceita' >&2
  exit 1
fi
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
