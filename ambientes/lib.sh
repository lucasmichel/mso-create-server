#!/usr/bin/env bash
set -Eeuo pipefail

ambiente_fail() {
  printf 'ERRO: %s\n' "$*" >&2
  exit 1
}

ambiente_require_ubuntu() {
  [[ -r /etc/os-release ]] || ambiente_fail 'não foi possível identificar o sistema operacional.'
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 26.04 && "${VERSION_CODENAME:-}" == resolute ]] ||
    ambiente_fail "os scripts atuais foram preparados para Ubuntu 26.04 LTS (resolute); detectado: ${PRETTY_NAME:-desconhecido}."
  command -v apt-get >/dev/null || ambiente_fail 'apt-get não está disponível.'
  command -v systemctl >/dev/null || ambiente_fail 'systemd/systemctl não está disponível.'
}

ambiente_require_root() {
  [[ "$EUID" -eq 0 ]] || ambiente_fail "execute com sudo, por exemplo: sudo bash $0"
}

ambiente_install_base() {
  DEBIAN_FRONTEND=noninteractive apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl git gnupg make openssl
}

ambiente_install_docker() {
  local mode="$1"
  local keyring=/etc/apt/keyrings/docker.asc
  local source=/etc/apt/sources.list.d/docker.sources
  local expected

  if [[ "$mode" == rootless ]] && { systemctl is-active --quiet docker.service || systemctl is-active --quiet docker.socket; }; then
    ambiente_fail 'Docker rootful já está ativo. Revise-o manualmente antes de preparar Docker rootless; não interrompi serviços existentes.'
  fi

  install -d -m 0755 /etc/apt/keyrings
  expected="Types: deb\nURIs: https://download.docker.com/linux/ubuntu\nSuites: resolute\nComponents: stable\nArchitectures: $(dpkg --print-architecture)\nSigned-By: $keyring"
  if [[ -e "$source" ]] && ! cmp -s "$source" <(printf '%b\n' "$expected"); then
    ambiente_fail "$source já existe com outra configuração; preservei o arquivo. Revise o repositório Docker antes de continuar."
  fi
  if [[ ! -s "$keyring" ]]; then
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$keyring"
    chmod 0644 "$keyring"
  fi
  if [[ ! -e "$source" ]]; then
    printf '%b\n' "$expected" > "$source"
    chmod 0644 "$source"
  fi
  DEBIAN_FRONTEND=noninteractive apt-get update
  if [[ "$mode" == rootless ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras dbus-user-session uidmap slirp4netns fuse-overlayfs
    # O pacote oficial pode iniciar o daemon rootful. O perfil dev usa somente
    # o daemon rootless exigido pelo projeto.
    systemctl disable --now docker.service docker.socket >/dev/null 2>&1 || true
  else
    DEBIAN_FRONTEND=noninteractive apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    systemctl enable --now docker
  fi
}

ambiente_setup_rootless_user() {
  local user="${MSO_USER:-${SUDO_USER:-}}"
  local home uid
  [[ -n "$user" && "$user" != root ]] ||
    ambiente_fail 'informe a conta Linux de desenvolvimento com MSO_USER=nome ao executar com sudo.'
  getent passwd "$user" >/dev/null || ambiente_fail "a conta MSO_USER=$user não existe. Crie/valide a conta antes do provisionamento."
  home="$(getent passwd "$user" | cut -d: -f6)"
  uid="$(id -u "$user")"
  [[ -n "$home" && -d "$home" ]] || ambiente_fail "o diretório pessoal de $user não foi encontrado."
  command -v loginctl >/dev/null || ambiente_fail 'loginctl não está disponível para habilitar o daemon rootless no boot.'

  loginctl enable-linger "$user"
  systemctl start "user@${uid}.service"
  if [[ ! -e "$home/.config/systemd/user/docker.service" ]]; then
    runuser -u "$user" -- env \
      HOME="$home" XDG_RUNTIME_DIR="/run/user/$uid" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
      dockerd-rootless-setuptool.sh install
  fi
  runuser -u "$user" -- env \
    HOME="$home" XDG_RUNTIME_DIR="/run/user/$uid" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
    systemctl --user enable --now docker
}

ambiente_install_host_data_packages() {
  local keyring=/usr/share/keyrings/redis-archive-keyring.gpg
  local source=/etc/apt/sources.list.d/redis.list
  local source_line="deb [signed-by=$keyring] https://packages.redis.io/deb resolute main"
  local policy_rc=/usr/sbin/policy-rc.d
  local policy_created=0

  [[ ! -e "$policy_rc" ]] || ambiente_fail "$policy_rc já existe; não vou substituí-lo."
  if [[ -e "$source" ]] && ! cmp -s "$source" <(printf '%s\n' "$source_line"); then
    ambiente_fail "$source já existe com outra configuração; preservei o arquivo."
  fi
  if systemctl is-active --quiet postgresql.service ||
     systemctl list-units --type=service --state=active --no-legend 'postgresql@*.service' | grep -q . ||
     systemctl is-active --quiet redis-server.service; then
    ambiente_fail 'PostgreSQL ou Redis já está ativo. Revise os serviços existentes antes de instalar pacotes.'
  fi
  shopt -s nullglob
  for existing_pg_conf in /etc/postgresql/*/*/postgresql.conf; do
    [[ "$existing_pg_conf" == /etc/postgresql/18/main/postgresql.conf ]] ||
      ambiente_fail "há outro cluster PostgreSQL em $existing_pg_conf; revise-o antes de continuar."
  done

  DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-common
  [[ -x /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh ]] ||
    ambiente_fail 'o instalador oficial do repositório PGDG não foi encontrado.'
  /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y resolute
  install -d -m 0755 /usr/share/keyrings
  if [[ ! -s "$keyring" ]]; then
    curl -fsSL https://packages.redis.io/gpg | gpg --dearmor --yes -o "$keyring"
    chmod 0644 "$keyring"
  fi
  if [[ ! -e "$source" ]]; then
    printf '%s\n' "$source_line" > "$source"
    chmod 0644 "$source"
  fi
  DEBIAN_FRONTEND=noninteractive apt-get update

  cat > "$policy_rc" <<'EOF'
#!/bin/sh
exit 101
EOF
  chmod 0755 "$policy_rc"
  policy_created=1
  cleanup_policy() {
    if [[ "$policy_created" == 1 ]]; then
      rm -f "$policy_rc"
    fi
  }
  trap cleanup_policy EXIT
  DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-18 postgresql-client-18 redis
  rm -f "$policy_rc"
  policy_created=0
  trap - EXIT
  systemctl disable postgresql.service postgresql@18-main.service redis-server.service >/dev/null 2>&1 || true
}

ambiente_configure_staging_data() {
  local pg_conf=/etc/postgresql/18/main/postgresql.conf
  local redis_conf=/etc/redis/redis.conf
  local tmp ready

  [[ -f "$pg_conf" ]] || ambiente_fail "cluster PostgreSQL 18 não foi criado em $pg_conf."
  [[ -f "$redis_conf" ]] || ambiente_fail "configuração do Redis não encontrada em $redis_conf."
  for conf in "$pg_conf" "$redis_conf"; do
    [[ -e "${conf}.pre-mso-staging" ]] || cp -a "$conf" "${conf}.pre-mso-staging"
  done

  pg_conftool 18 main set listen_addresses 127.0.0.1
  sed -i -E "s/^listen_addresses = 127[.]0[.]0[.]1$/listen_addresses = '127.0.0.1'/" "$pg_conf"
  pg_conftool 18 main set port 15432
  pg_conftool 18 main set password_encryption scram-sha-256
  grep -Fqx "listen_addresses = '127.0.0.1'" "$pg_conf" ||
    ambiente_fail "listen_addresses não ficou restrito a loopback em $pg_conf."

  tmp="$(mktemp "${redis_conf}.XXXXXX")"
  awk '
    /^[[:space:]]*#/ { print; next }
    $1 == "bind" || $1 == "port" || $1 == "protected-mode" { next }
    { print }
  ' "$redis_conf" > "$tmp"
  cat >> "$tmp" <<'EOF'

# MSO staging: loopback only until private access is approved.
bind 127.0.0.1 ::1
port 16379
protected-mode yes
EOF
  chown --reference="$redis_conf" "$tmp"
  chmod --reference="$redis_conf" "$tmp"
  mv "$tmp" "$redis_conf"

  systemctl enable postgresql.service
  systemctl enable --now postgresql@18-main.service redis-server.service
  systemctl is-active --quiet postgresql@18-main.service || ambiente_fail 'PostgreSQL 18 não iniciou.'
  systemctl is-active --quiet redis-server.service || ambiente_fail 'Redis não iniciou.'

  ready=0
  for _ in {1..30}; do
    if pg_isready -h 127.0.0.1 -p 15432 >/dev/null 2>&1 &&
       redis-cli -h 127.0.0.1 -p 16379 ping 2>/dev/null | grep -qx PONG; then
      ready=1
      break
    fi
    sleep 1
  done
  [[ "$ready" == 1 ]] || ambiente_fail 'PostgreSQL/Redis não responderam nas portas configuradas.'

  cat <<'EOF'
PostgreSQL 18 e Redis ativos e habilitados no boot, limitados a loopback:
  PostgreSQL: 127.0.0.1:15432
  Redis: 127.0.0.1/::1:16379
Firewall não alterado. Defina interface privada, origem dos containers,
autenticação e regras de firewall antes de permitir acesso dos containers.
EOF
}
