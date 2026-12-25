#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ambientes/lib.sh"

case "${1:-}" in
  --help|-h)
    cat <<'EOF'
Prepara apenas a base do host Ubuntu 26.04 para produção MSO.
Uso: sudo bash producao.sh [--check]

Instala Docker Engine e Compose. Prepara, sem ativar, a manutenção semanal.
Não cria banco, firewall, usuários técnicos,
segredos ou serviços Compose: produção ainda não tem procedimentos/artefatos
versionados. Aplique esses componentes somente após definir e revisar seus
contratos em infra/environments/prod/.
EOF
    exit 0 ;;
  --check|'') ;;
  *) ambiente_fail "opção desconhecida: $1 (use --help)." ;;
esac

ambiente_begin prd "${1:-}"
ambiente_install_base prd
ambiente_install_docker rootful
bash "$SCRIPT_DIR/manutencao.sh" --stage

cat <<'EOF'
Base Docker instalada para produção. O host ainda não está pronto para receber
tráfego ou dados reais: faltam stack versionada, segredos segregados, política
de firewall/acesso, backup externo, monitoramento e critérios de liberação.
EOF
