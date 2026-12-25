#!/usr/bin/env bash
set -u

case "${1:-}" in
  --help|-h)
    printf 'Uso: sudo bash verificar.sh\nMostra o estado efetivo do host sem alterar serviços ou configurações.\n'
    exit 0 ;;
  '') ;;
  *) printf 'Opção desconhecida: %s\n' "$1" >&2; exit 2 ;;
esac

[[ "$EUID" -eq 0 ]] || { printf 'Execute com sudo para inspecionar serviços e regras.\n' >&2; exit 1; }

report() {
  local title="$1"
  shift
  printf '\n%s\n' "$title"
  if ! command -v "$1" >/dev/null; then
    printf 'Comando indisponível: %s\n' "$1"
  elif ! "$@"; then
    printf 'Consulta sem resultado ou com erro.\n'
  fi
}

ssh_policy() (
  set -o pipefail
  sshd -t && sshd -T | grep -E '^(port|listenaddress|permitrootlogin|pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|authenticationmethods|allowusers) '
)

docker_publications() {
  if systemctl is-active --quiet docker.service; then
    docker --host unix:///run/docker.sock info --format 'Logs: {{.LoggingDriver}} | Live restore: {{.LiveRestoreEnabled}}'
    docker --host unix:///run/docker.sock ps --format '{{.Names}}  {{.Ports}}'
  else
    printf 'Docker de sistema inativo. Para rootless, consulte o contexto do usuário.\n'
  fi
}

report 'Política SSH global (avalie Match com sshd -T -C)' ssh_policy
report 'Unidades SSH' systemctl list-units --all ssh.service ssh.socket
report 'Listeners TCP e UDP, IPv4 e IPv6' ss -lntup
report 'Firewall UFW' ufw status verbose
report 'Encaminhamento IPv4 (iptables)' iptables -S FORWARD
report 'Encaminhamento IPv6 (iptables)' ip6tables -S FORWARD
report 'Filtro Docker IPv4 (backend iptables)' iptables -S DOCKER-USER
report 'Filtro Docker IPv6 (backend iptables)' ip6tables -S DOCKER-USER
report 'Regras nftables' nft list ruleset
report 'Containers publicados pelo Docker de sistema' docker_publications
report 'Fail2ban para SSH' fail2ban-client status sshd
report 'Timers de atualização' systemctl list-timers --all 'apt-daily*' 'mso-maintenance*'
report 'Sincronização de horário' timedatectl status
report 'Espaço em disco' df -h / /var
report 'Inodes' df -i / /var
report 'Memória' free -h
report 'Parâmetros de rede' sysctl net.ipv4.ip_forward net.ipv4.tcp_syncookies \
  net.ipv4.icmp_echo_ignore_broadcasts net.ipv4.conf.all.accept_redirects \
  net.ipv6.conf.all.accept_redirects
