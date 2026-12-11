#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ambientes/lib.sh"

case "${1:-}" in
  --help|-h)
    cat <<'EOF'
Prepara o host Ubuntu 26.04 para homologação MSO.
Uso: sudo bash homologacao.sh [--check]

Instala Docker Engine/Compose e configura PostgreSQL 18 e Redis em loopback
nas portas 15432/16379. Não abre firewall nem inicia Compose: a stack HML ainda
não tem serviços versionados. Defina IP privado, rede dos containers e regras
de acesso antes de permitir conexões dos containers aos bancos.
EOF
    exit 0 ;;
  --check)
    ambiente_require_ubuntu
    printf 'Pré-voo OK: Ubuntu 26.04; sem deploy automático da aplicação.\n'
    exit 0 ;;
  '') ;;
  *) ambiente_fail "opção desconhecida: $1 (use --help)." ;;
esac

ambiente_require_root
ambiente_require_ubuntu
ambiente_install_base
ambiente_install_docker rootful
ambiente_install_host_data_packages
ambiente_configure_staging_data

cat <<'EOF'
Host de homologação preparado. Os serviços Docker de aplicação continuam
pendentes de Compose versionado. PostgreSQL e Redis estão restritos a loopback;
não abra as portas 15432/16379 publicamente.
EOF
