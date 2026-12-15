#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ambientes/lib.sh
source "$SCRIPT_DIR/ambientes/lib.sh"
# shellcheck source=ambientes/hml-rootless.sh
source "$SCRIPT_DIR/ambientes/hml-rootless.sh"

case "${1:-}" in
  --help|-h)
    cat <<'EOF'
Prepara a prévia privada de homologação MSO em Ubuntu 26.04.
Uso: sudo bash homologacao.sh [--check | --verify]
     sudo bash homologacao.sh --legacy-loopback [--check]

Fluxo padrão: Docker/Compose rootless e PostgreSQL 18 + Redis ACL por sockets
Unix na conta dedicada mso-cerebro-hml. Não publica portas nem faz deploy.
--check: pré-checagem sem mudanças. --verify: verifica os serviços existentes.
--legacy-loopback: antigo Docker de sistema e bancos em TCP loopback, não serve
para recriar a prévia privada do Cérebro. Use apenas em outro host dedicado.
EOF
    exit 0 ;;
  --verify)
    [[ "$#" == 1 && "$EUID" == 0 ]] || ambiente_fail 'execute apenas sudo bash homologacao.sh --verify.'
    ambiente_require_ubuntu
    hml_check_account
    hml_as_user verify
    exit ;;
  --legacy-loopback)
    shift
    [[ "$#" -le 1 && ( -z "${1:-}" || "$1" == --check ) ]] ||
      ambiente_fail 'use --legacy-loopback [--check].'
    [[ ! -e "$hml_home" && ! -L "$hml_home" ]] ||
      ambiente_fail 'a conta da prévia privada existe; não configure Docker de sistema neste host.'
    ambiente_begin hml "${1:-}"
    ambiente_install_base hml
    ambiente_install_docker rootful
    ambiente_install_host_data_packages hml
    ambiente_configure_staging_data
    printf 'Perfil legado: PostgreSQL e Redis restritos a TCP loopback; sem deploy.\n'
    exit ;;
  --check|'')
    [[ "$#" -le 1 ]] || ambiente_fail 'use homologacao.sh [--check].'
    ;;
  *) ambiente_fail "opção desconhecida: $1 (use --help)." ;;
esac

ambiente_begin hml-rootless "${1:-}"
ambiente_install_base hml-rootless
hml_setup_account
hml_as_user prepare
ambiente_install_docker rootless
hml_install_data_packages
ambiente_setup_rootless_user
hml_as_user configure
hml_as_user verify
printf 'Host preparado para a prévia privada de homologação. Nenhuma aplicação publicada.\n'
