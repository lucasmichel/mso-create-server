#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ambientes/lib.sh"

case "${1:-}" in
  --help|-h)
    cat <<'EOF'
Instala dependências do host para desenvolvimento local MSO no Ubuntu 26.04.
Uso: sudo bash desenvolvimento.sh [--check]

Instala Docker Engine rootless, Compose, PostgreSQL 18 e Redis. Não inicia a
stack de aplicação; depois, no usuário normal e na raiz do checkout, rode:
  make MSO_WSL_ROOTLESS=1 setup
  make MSO_WSL_ROOTLESS=1 host-setup
  make MSO_WSL_ROOTLESS=1 bootstrap-dev
EOF
    exit 0 ;;
  --check|'') ;;
  *) ambiente_fail "opção desconhecida: $1 (use --help)." ;;
esac

ambiente_begin dev "${1:-}"
ambiente_install_base dev
ambiente_install_docker rootless
ambiente_install_host_data_packages dev
ambiente_setup_rootless_user

cat <<'EOF'
Dependências do host instaladas e daemon rootless habilitado para o usuário.
Não use sudo para executar Docker/Compose. Na raiz deste checkout e no usuário
normal, execute os comandos make exibidos em --help.
EOF
