#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
case "${1:-}" in
  --help|-h)
    cat <<'HELP'
Uso: sudo bash manutencao.sh --stage | --activate
--stage: instala os arquivos versionados, sem ativar timer nem alterar APT.
--activate: após configurar /etc/mso-maintenance/config.json e comprovar a
cooperação com todos os deploys, valida a saúde, instala a política APT de
segurança e habilita os serviços. Não resolve/instala atualizações imediatamente.
Somente VPS Ubuntu 26.04, nunca o desktop Mint. Veja README.md.
HELP
    exit 0 ;;
  --stage|--activate) ;;
  *) echo 'ERRO: use --help, --stage ou --activate.' >&2; exit 1 ;;
esac
[[ "$#" == 1 && "$EUID" == 0 ]] || { echo 'ERRO: execute o instalador como root e com uma única opção.' >&2; exit 1; }

trusted_source_path() {
  local path="$1" owner group mode
  [[ ! -L "$path" ]] || { echo "ERRO: caminho de origem é link simbólico: $path." >&2; exit 1; }
  if [[ -d "$path" ]]; then
    owner="$(stat -c '%u' -- "$path")"
    group="$(stat -c '%g' -- "$path")"
    mode="$(stat -c '%a' -- "$path")"
    [[ "$owner:$group" == 0:0 ]] && (( (8#$mode & 022) == 0 && (8#$mode & 07000) == 0 )) ||
      { echo "ERRO: diretório de origem não é privado root:root: $path." >&2; exit 1; }
    return
  fi
  [[ -f "$path" ]] || { echo "ERRO: arquivo de origem ausente ou inválido: $path." >&2; exit 1; }
  owner="$(stat -c '%u' -- "$path")"
  group="$(stat -c '%g' -- "$path")"
  mode="$(stat -c '%a' -- "$path")"
  [[ "$owner:$group" == 0:0 ]] && (( (8#$mode & 022) == 0 && (8#$mode & 07000) == 0 )) ||
    { echo "ERRO: arquivo de origem não é privado root:root: $path." >&2; exit 1; }
}

[[ "$SCRIPT_DIR" == "$(readlink -f -- "$SCRIPT_DIR")" ]] || {
  echo 'ERRO: caminho de origem não é canônico.' >&2; exit 1;
}
path="$SCRIPT_DIR"
while [[ "$path" != / ]]; do
  trusted_source_path "$path"
  path="$(dirname -- "$path")"
done
for path in "$SCRIPT_DIR/manutencao.sh" "$SCRIPT_DIR/ambientes" \
  "$SCRIPT_DIR/manutencao" \
  "$SCRIPT_DIR/ambientes/lib.sh" \
  "$SCRIPT_DIR/manutencao/weekly.py" "$SCRIPT_DIR/manutencao/deploy-allowed.py" \
  "$SCRIPT_DIR/manutencao/hml.example.json" "$SCRIPT_DIR/manutencao/99zz-mso-weekly-security" \
  "$SCRIPT_DIR/manutencao/mso-maintenance.service" "$SCRIPT_DIR/manutencao/mso-maintenance.timer" \
  "$SCRIPT_DIR/manutencao/mso-maintenance-postboot.service"; do
  trusted_source_path "$path"
done

source "$SCRIPT_DIR/ambientes/lib.sh"
ambiente_require_ubuntu
for cmd in python3 apt-config unattended-upgrade systemd-analyze; do
  command -v "$cmd" >/dev/null || ambiente_fail "dependência ausente: $cmd."
done

src="$SCRIPT_DIR/manutencao"
runner=/usr/local/libexec/mso-maintenance/weekly.py
gate=/usr/local/libexec/mso-maintenance/deploy-allowed.py
policy=/etc/apt/apt.conf.d/99zz-mso-weekly-security
config=/etc/mso-maintenance/config.json
unit_dir=/etc/systemd/system
units=(mso-maintenance.timer mso-maintenance.service mso-maintenance-postboot.service)

# Pré-voo todos os alvos antes de instalar. Nunca reutilize arquivo privilegiado
# por igualdade de conteúdo sem também validar tipo, proprietário e permissões.
ambiente_existing_protected_matches "$runner" 0 0 cat "$src/weekly.py"
ambiente_existing_protected_matches "$gate" 0 0 cat "$src/deploy-allowed.py"
for unit in "${units[@]}"; do
  ambiente_existing_protected_matches "$unit_dir/$unit" 0 0 cat "$src/$unit"
  dropin_dir="$unit_dir/$unit.d"
  [[ ! -e "$dropin_dir" && ! -L "$dropin_dir" ]] || ambiente_fail "drop-in de unidade requer revisão: $dropin_dir."
  load_state="$(systemctl show --property=LoadState --value "$unit")"
  if [[ "$load_state" != not-found ]]; then
    fragment="$(systemctl show --property=FragmentPath --value "$unit")"
    dropins="$(systemctl show --property=DropInPaths --value "$unit")"
    [[ "$fragment" == "$unit_dir/$unit" && -z "$dropins" ]] ||
      ambiente_fail "unidade ativa fora do caminho canônico ou com drop-in: $unit."
  fi
  enabled_state="$(systemctl is-enabled "$unit" 2>/dev/null || true)"
  ambiente_validate_maintenance_unit_state "$unit" "$load_state" "$enabled_state" ||
    ambiente_fail "estado ativo/habilitado/inesperado na unidade de manutenção $unit (${enabled_state:-desconhecido})."
  if systemctl is-active --quiet "$unit"; then
    ambiente_fail "unidade de manutenção já ativa/habilitada; revisão manual obrigatória: $unit."
  fi
done
ambiente_existing_protected_matches /etc/mso-maintenance/hml.example.json 0 0 cat "$src/hml.example.json"
if [[ "$1" == --activate ]]; then
  ambiente_existing_protected_matches "$policy" 0 0 cat "$src/99zz-mso-weekly-security"
  ambiente_validate_protected_file "$config" || ambiente_fail 'configuração real não é root:root ou tem permissões inseguras.'
  [[ "$(stat -c '%a' -- "$config")" == 600 ]] || ambiente_fail 'configuração real deve ter modo 0600.'
fi
for dir in /usr/local/libexec/mso-maintenance /etc/mso-maintenance /var/lib/mso-maintenance-gate; do
  [[ ! -L "$dir" ]] || ambiente_fail "link simbólico inesperado em $dir."
  if [[ -e "$dir" ]]; then
    ambiente_validate_protected_directory "$dir" ||
      ambiente_fail "diretório existente não pertence a root: $dir."
    mode="$(stat -c '%a' "$dir")"
    (( (8#$mode & 022) == 0 )) || ambiente_fail "diretório gravável por terceiros: $dir."
    [[ "$mode" == 755 ]] || ambiente_fail "diretório de manutenção deve ser root:root 0755: $dir."
  else
    mode=0755
    install -d -o root -g root -m "$mode" "$dir"
  fi
done
ambiente_install_file "$runner" cat "$src/weekly.py"
ambiente_install_file "$gate" cat "$src/deploy-allowed.py"
ambiente_install_file /etc/mso-maintenance/hml.example.json cat "$src/hml.example.json"
for unit in "${units[@]}"; do
  ambiente_install_file "$unit_dir/$unit" cat "$src/$unit"
done
systemd-analyze verify "${units[@]/#/$unit_dir/}"
systemctl daemon-reload
if [[ "$1" == --stage ]]; then
  printf 'MSO_MAINTENANCE_STAGED: serviço e timer instalados, sem ativação ou mudança do APT.\n'
  exit 0
fi

# A ativação não executa os patches nem reinicia. Falhas antes do aceite
# preservam a rotina nativa de segurança removendo apenas a política nova.
python3 "$runner" --check
if systemctl is-active --quiet apt-daily-upgrade.service; then
  ambiente_fail 'apt-daily-upgrade ativo; aguarde a conclusão antes da ativação.'
fi
new_policy=false
timer_pre=false
boot_pre=false
systemctl is-enabled --quiet mso-maintenance.timer && timer_pre=true
systemctl is-enabled --quiet mso-maintenance-postboot.service && boot_pre=true
if [[ ! -e "$policy" ]]; then new_policy=true; fi
rollback_activation() {
  [[ "$timer_pre" == true ]] || systemctl disable --now mso-maintenance.timer || true
  [[ "$boot_pre" == true ]] || systemctl disable mso-maintenance-postboot.service || true
  if [[ "$new_policy" == true && -f "$policy" && ! -L "$policy" ]] &&
    cmp -s "$policy" "$src/99zz-mso-weekly-security"; then
    rm -- "$policy"
  fi
}
# EXIT cobre falhas de comandos e sinais tratados; desarma somente após aceite.
activation_done=false
trap 'if [[ "$activation_done" == false ]]; then rollback_activation; fi' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ambiente_install_file "$policy" cat "$src/99zz-mso-weekly-security"
python3 "$runner" --check-policy
systemctl enable mso-maintenance-postboot.service
systemctl enable --now mso-maintenance.timer
systemctl is-active --quiet mso-maintenance.timer
activation_done=true
trap - EXIT INT TERM
printf 'MSO_MAINTENANCE_ENABLED: sábados 00h America/Recife.\n'
