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

for script in desenvolvimento.sh homologacao.sh producao.sh verificar.sh; do
  bash "$script" --help >/dev/null
  if bash "$script" --opcao-invalida >/dev/null 2>&1; then
    exit 1
  fi
done

# Exercita o despacho do ponto de entrada sem apt, systemd nem conta real.
(
  mkdir "$tmp/ambientes"
  trap 'rm -f -- "$tmp/homologacao.sh" "$tmp/ambientes/lib.sh" "$tmp/ambientes/hml-rootless.sh"; rmdir -- "$tmp/ambientes"' EXIT
  cp homologacao.sh "$tmp/homologacao.sh"
  cat > "$tmp/ambientes/lib.sh" <<'EOF'
ambiente_fail() { exit 1; }
ambiente_begin() { printf 'begin:%s:%s\n' "$1" "$2"; [[ "$2" != --check ]] || exit 0; }
ambiente_install_base() { printf 'base:%s\n' "$1"; }
ambiente_install_docker() { printf 'docker:%s\n' "$1"; }
ambiente_install_host_data_packages() { printf 'dados-legado:%s\n' "$1"; }
ambiente_configure_staging_data() { printf 'config-legado\n'; }
ambiente_setup_rootless_user() { printf 'systemd-user\n'; }
EOF
  cat > "$tmp/ambientes/hml-rootless.sh" <<'EOF'
hml_home="$PWD/fake-conta-hml"
hml_setup_account() { printf 'conta-hml\n'; }
hml_as_user() { printf 'usuario:%s\n' "$1"; }
hml_install_data_packages() { printf 'dados-privados\n'; }
EOF
  [[ "$(bash "$tmp/homologacao.sh" --check)" == 'begin:hml-rootless:--check' ]]
  [[ "$(bash "$tmp/homologacao.sh" --legacy-loopback --check)" == 'begin:hml:--check' ]]
  out="$(bash "$tmp/homologacao.sh")"
  expected=$'begin:hml-rootless:\nbase:hml-rootless\nconta-hml\nusuario:prepare\ndocker:rootless\ndados-privados\nsystemd-user\nusuario:configure\nusuario:verify'
  [[ "$out" == "$expected"$'\n'* ]]
  out="$(bash "$tmp/homologacao.sh" --legacy-loopback)"
  expected=$'begin:hml:\nbase:hml\ndocker:rootful\ndados-legado:hml\nconfig-legado'
  [[ "$out" == "$expected"$'\n'* ]]
  if bash "$tmp/homologacao.sh" --legacy-loopback --verify; then exit 1; fi
  if bash "$tmp/homologacao.sh" --check --legacy-loopback; then exit 1; fi
)
