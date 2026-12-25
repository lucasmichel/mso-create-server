#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ambientes/lib.sh"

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
  *) ambiente_fail 'use --help, --stage ou --activate.' ;;
esac
[[ "$#" == 1 && "$EUID" == 0 ]] || ambiente_fail 'execute o instalador com sudo e uma única opção.'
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

# Pré-voo todos os alvos antes de instalar. Nunca sobrescreva configuração divergente.
ambiente_existing_matches "$runner" cat "$src/weekly.py"
ambiente_existing_matches "$gate" cat "$src/deploy-allowed.py"
for unit in "${units[@]}"; do
  ambiente_existing_matches "$unit_dir/$unit" cat "$src/$unit"
done
ambiente_existing_matches /etc/mso-maintenance/hml.example.json cat "$src/hml.example.json"
if [[ "$1" == --activate ]]; then
  ambiente_existing_matches "$policy" cat "$src/99zz-mso-weekly-security"
  [[ -f "$config" && ! -L "$config" ]] || ambiente_fail 'configuração real ausente; não ative com o exemplo.'
fi
for dir in /usr/local/libexec/mso-maintenance /etc/mso-maintenance /var/lib/mso-maintenance-gate; do
  [[ ! -L "$dir" ]] || ambiente_fail "link simbólico inesperado em $dir."
  if [[ -e "$dir" ]]; then
    [[ -d "$dir" && "$(stat -c '%u' "$dir")" == 0 ]] ||
      ambiente_fail "diretório existente não pertence a root: $dir."
    mode="$(stat -c '%a' "$dir")"
    (( (8#$mode & 022) == 0 )) || ambiente_fail "diretório gravável por terceiros: $dir."
    if [[ "$dir" == /var/lib/mso-maintenance-gate ]]; then
      [[ "$mode" == 755 ]] || ambiente_fail 'diretório do gate deve ser root:root 0755.'
    fi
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
