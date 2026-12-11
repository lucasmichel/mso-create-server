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
  --check)
    ambiente_require_ubuntu
    printf 'Pré-voo OK: Ubuntu 26.04; seriam instalados Docker rootless, PostgreSQL 18 e Redis.\n'
    exit 0 ;;
  '') ;;
  *) ambiente_fail "opção desconhecida: $1 (use --help)." ;;
esac

ambiente_require_root
ambiente_require_ubuntu
ambiente_install_base
ambiente_install_docker rootless
ambiente_install_host_data_packages
ambiente_setup_rootless_user

cat <<'EOF'
Dependências do host instaladas e daemon rootless habilitado para o usuário.
Não use sudo para executar Docker/Compose. Na raiz deste checkout e no usuário
normal, execute os comandos make exibidos em --help.
EOF
