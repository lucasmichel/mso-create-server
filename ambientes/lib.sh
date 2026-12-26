#!/usr/bin/env bash
set -Eeuo pipefail
umask 022

readonly docker_repo=https://download.docker.com/linux/ubuntu
readonly pgdg_repo=https://apt.postgresql.org/pub/repos/apt
readonly redis_repo=https://packages.redis.io/deb
readonly docker_key=/etc/apt/keyrings/docker.asc
readonly pgdg_key=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
readonly redis_key=/usr/share/keyrings/redis-archive-keyring.gpg
readonly docker_source=/etc/apt/sources.list.d/docker.sources
readonly pgdg_source=/etc/apt/sources.list.d/pgdg.sources
readonly redis_source=/etc/apt/sources.list.d/redis.list
readonly docker_config=/etc/docker/daemon.json
readonly policy_rc=/usr/sbin/policy-rc.d
readonly data_owner=/var/lib/mso-provision/host-data

ambiente_fail() {
  printf 'ERRO: %s\n' "$*" >&2
  exit 1
}

ambiente_require_ubuntu() {
  [[ -r /etc/os-release ]] || ambiente_fail 'não foi possível identificar o sistema operacional.'
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 26.04 && "${VERSION_CODENAME:-}" == resolute ]] ||
    ambiente_fail "Ubuntu 26.04 (resolute) é obrigatório; detectado: ${PRETTY_NAME:-desconhecido}."
  command -v apt-get >/dev/null || ambiente_fail 'apt-get não está disponível.'
  [[ "$(systemctl is-system-running || true)" =~ ^(running|degraded)$ ]] ||
    ambiente_fail 'systemd não está operacional.'
}

ambiente_begin() {
  local profile="$1" option="${2:-}"
  if [[ "$option" != --check ]]; then
    [[ "$EUID" -eq 0 ]] || ambiente_fail "execute com sudo: sudo bash $0"
    exec 9>/run/lock/mso-provision.lock
    flock -n 9 || ambiente_fail 'já existe um provisionamento MSO em execução.'
  fi
  ambiente_preflight "$profile"
  printf 'Pré-voo OK para %s.\n' "$profile"
  if [[ "$option" == --check ]]; then
    exit 0
  fi
  trap 'printf "ERRO: %s:%s (status %s). Consulte a saída do provisionamento.\n" "${BASH_SOURCE[0]}" "$LINENO" "$?" >&2' ERR
}

ambiente_docker_source() {
  printf 'Types: deb\nURIs: %s\nSuites: resolute\nComponents: stable\nArchitectures: %s\nSigned-By: %s\n' \
    "$docker_repo" "$(dpkg --print-architecture)" "$docker_key"
}

ambiente_pgdg_source() {
  printf 'Types: deb\nURIs: %s\nSuites: resolute-pgdg\nComponents: main\nSigned-By: %s\n' "$pgdg_repo" "$pgdg_key"
}

ambiente_redis_source() {
  printf 'deb [signed-by=%s] %s resolute main\n' "$redis_key" "$redis_repo"
}

ambiente_docker_config() {
  cat <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "5" },
  "no-new-privileges": true,
  "live-restore": true,
  "userland-proxy": false,
  "ip": "127.0.0.1",
  "default-network-opts": {
    "bridge": { "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1" }
  }
}
EOF
}

ambiente_policy() {
  cat <<'EOF'
#!/bin/sh
# mso-create-server: proteção temporária durante instalação APT
case "$1" in
  docker|docker.service|docker.socket|containerd|containerd.service|postgresql|postgresql.service|postgresql@*.service|redis-server|redis-server.service)
    exit 101 ;;
esac
exit 0
EOF
}

ambiente_existing_matches() {
  local path="$1"
  shift
  [[ ! -L "$path" ]] || ambiente_fail "link simbólico inesperado em $path."
  if [[ -e "$path" ]]; then
    [[ -f "$path" ]] && cmp -s "$path" <("$@") ||
      ambiente_fail "$path tem configuração diferente. Revise antes de prosseguir."
  fi
}

ambiente_validate_protected_file() {
  local path="$1" owner="${2:-0}" group="${3:-0}" mode
  [[ ! -L "$path" && -f "$path" ]] || return 1
  [[ "$(stat -c '%u:%g' -- "$path")" == "$owner:$group" ]] || return 1
  mode="$(stat -c '%a' -- "$path")"
  (( (8#$mode & 022) == 0 && (8#$mode & 07000) == 0 ))
}

ambiente_validate_protected_directory() {
  local path="$1" owner="${2:-0}" group="${3:-0}" mode
  [[ ! -L "$path" && -d "$path" ]] || return 1
  [[ "$(stat -c '%u:%g' -- "$path")" == "$owner:$group" ]] || return 1
  mode="$(stat -c '%a' -- "$path")"
  (( (8#$mode & 022) == 0 && (8#$mode & 07000) == 0 ))
}

ambiente_validate_maintenance_unit_state() {
  local unit="$1" load_state="$2" enabled_state="$3"
  [[ "$load_state" == not-found ]] && [[ "$enabled_state" == not-found || -z "$enabled_state" ]] && return 0
  [[ "$load_state" == loaded ]] || return 1
  if [[ "$unit" == mso-maintenance.service ]]; then
    [[ "$enabled_state" == static ]]
  else
    [[ "$enabled_state" == disabled ]]
  fi
}

ambiente_existing_protected_matches() {
  local path="$1" owner="$2" group="$3"
  shift 3
  if [[ ! -e "$path" && ! -L "$path" ]]; then
    return 0
  fi
  ambiente_validate_protected_file "$path" "$owner" "$group" ||
    ambiente_fail "arquivo privilegiado existente inseguro em $path."
  ambiente_existing_matches "$path" "$@"
}

ambiente_check_source() {
  local expected="$1" repo_host="$2" path
  shift 2
  ambiente_existing_matches "$expected" "$@"
  for path in /etc/apt/sources.list /etc/apt/sources.list.d/*.{list,sources}; do
    [[ -f "$path" && "$path" != "$expected" ]] || continue
    if awk -v host="$repo_host" '/^[[:space:]]*#/ { next } index($0, host) { found=1 } END { exit !found }' "$path"; then
      ambiente_fail "fonte APT adicional para $repo_host em $path."
    fi
  done
}

ambiente_fetch() {
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 10 --max-time 30 --retry 2 "$@"
}

ambiente_check_repo() {
  local repo="$1" suite="$2"
  ambiente_fetch -o /dev/null "$repo/dists/$suite/InRelease" ||
    ambiente_fail "repositório indisponível: $repo ($suite)."
}

ambiente_rootless_user() {
  rootless_user="${MSO_USER:-${SUDO_USER:-$(id -un)}}"
  local account
  account="$(getent passwd "$rootless_user")" || ambiente_fail "conta de desenvolvimento inexistente: $rootless_user."
  IFS=: read -r _ _ rootless_uid _ _ rootless_home _ <<< "$account"
  [[ "$rootless_uid" =~ ^[0-9]+$ && "$rootless_uid" -ge 1000 && -d "$rootless_home" ]] ||
    ambiente_fail 'a conta rootless precisa de UID >= 1000 e diretório pessoal existente.'
  local mapping
  for mapping in /etc/subuid /etc/subgid; do
    [[ -r "$mapping" ]] &&
      awk -F: -v user="$rootless_user" -v uid="$rootless_uid" \
        '($1 == user || $1 == uid) && $3 >= 65536 { found=1 } END { exit !found }' "$mapping" ||
      ambiente_fail "reserve uma faixa de pelo menos 65536 IDs para $rootless_user em $mapping."
  done
  command -v loginctl >/dev/null || ambiente_fail 'loginctl não está disponível.'
}

ambiente_check_data() (
  local profile="$1" cluster units
  shopt -s nullglob
  local clusters=(/etc/postgresql/*/*/postgresql.conf)
  for cluster in "${clusters[@]}"; do
    [[ "$cluster" == /etc/postgresql/18/main/postgresql.conf ]] ||
      ambiente_fail "cluster PostgreSQL existente: $cluster."
  done
  units="$(systemctl list-units --type=service --state=active --no-legend 'postgresql@*.service')"
  if [[ -e "$data_owner" || -L "$data_owner" ]]; then
    [[ -f "$data_owner" && ! -L "$data_owner" && "$(cat "$data_owner")" == "$profile" ]] ||
      ambiente_fail 'marcador de bancos MSO inválido ou de outro perfil.'
  elif (( ${#clusters[@]} )) || [[ -e /etc/redis/redis.conf || -d /var/lib/redis || -d /var/lib/postgresql/18 ]] ||
    [[ -n "$units" ]] || systemctl is-active --quiet postgresql.service ||
    systemctl is-active --quiet redis-server.service; then
    ambiente_fail 'PostgreSQL ou Redis preexistente sem marcador MSO. Revise a propriedade manualmente.'
  fi
)

ambiente_preflight() {
  local profile="$1" path free
  ambiente_require_ubuntu
  command -v curl >/dev/null || ambiente_fail 'instale curl e ca-certificates antes de executar o pré-voo.'
  for path in / /var; do
    free="$(df -Pk "$path" | awk 'NR == 2 { print $4 }')"
    [[ "$free" =~ ^[0-9]+$ && "$free" -ge 2097152 ]] || ambiente_fail "menos de 2 GiB livres em $path."
  done

  ambiente_existing_matches "$policy_rc" ambiente_policy
  ambiente_check_source "$docker_source" download.docker.com ambiente_docker_source
  if [[ "$profile" == dev ]]; then
    ambiente_rootless_user
    if systemctl is-active --quiet docker.service || systemctl is-active --quiet docker.socket; then
      ambiente_fail 'Docker rootful está ativo no host de desenvolvimento.'
    fi
  else
    ambiente_existing_matches "$docker_config" ambiente_docker_config
    if [[ ! -f "$docker_config" ]] &&
      { systemctl is-active --quiet docker.service || systemctl is-active --quiet docker.socket; }; then
      ambiente_fail 'Docker ativo sem a configuração MSO. Planeje a migração manualmente.'
    fi
  fi
  if [[ "$profile" != prd ]]; then
    ambiente_check_data "$profile"
    ambiente_check_source "$pgdg_source" apt.postgresql.org ambiente_pgdg_source
    ambiente_check_source "$redis_source" packages.redis.io ambiente_redis_source
    if [[ "$profile" == hml ]] && systemctl is-active --quiet postgresql@18-main.service &&
      systemctl is-active --quiet redis-server.service; then
      [[ "$EUID" -ne 0 ]] || ambiente_check_staging_listeners
    fi
    ambiente_check_repo "$pgdg_repo" resolute-pgdg
    ambiente_check_repo "$redis_repo" resolute
  fi
  ambiente_check_repo "$docker_repo" resolute
}

ambiente_apt() {
  DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 "$@"
}

ambiente_install_base() {
  ambiente_apt -o APT::Update::Error-Mode=any update
  local packages=(ca-certificates curl gnupg)
  if [[ "$1" == dev ]]; then
    packages+=(git make openssl)
  else
    packages+=(python3 unattended-upgrades)
  fi
  ambiente_apt install -y --no-install-recommends "${packages[@]}"
}

ambiente_with_policy() (
  local tmp
  tmp="$(mktemp "${policy_rc}.mso.XXXXXX")"
  trap 'if [[ "$tmp" -ef "$policy_rc" ]]; then rm -f -- "$policy_rc"; fi; rm -f -- "$tmp"' EXIT
  # Compare antes de remover para preservar políticas do administrador.
  ambiente_existing_matches "$policy_rc" ambiente_policy
  if [[ -f "$policy_rc" ]]; then
    rm -- "$policy_rc"
  fi
  ambiente_policy > "$tmp"
  chmod 0755 "$tmp"
  ln -T -- "$tmp" "$policy_rc"
  trap 'exit 130' INT
  trap 'exit 143' TERM
  "$@"
)

ambiente_validate_key() {
  local actual
  actual="$(gpg --batch --no-options --no-keyring --homedir "$3" --with-colons --show-keys "$1" |
    awk -F: '$1 == "pub" { primary=1; next } $1 == "fpr" && primary { print $10; primary=0 }')"
  [[ "$actual" == "$2" ]] || ambiente_fail "fingerprint inesperado no keyring $1."
}

ambiente_install_key() (
  local path="$1" url="$2" fingerprint="$3" tmp
  install -d -m 0755 "$(dirname "$path")"
  tmp="$(mktemp -d "$(dirname "$path")/.mso-key.XXXXXX")"
  trap 'rm -f -- "$tmp/download" "$tmp/keyring"; rmdir -- "$tmp"' EXIT
  [[ ! -L "$path" ]] || ambiente_fail "link simbólico inesperado em $path."
  if [[ -e "$path" ]]; then
    ambiente_validate_key "$path" "$fingerprint" "$tmp"
    exit 0
  fi
  ambiente_fetch -o "$tmp/download" "$url"
  ambiente_validate_key "$tmp/download" "$fingerprint" "$tmp"
  if [[ "$path" == *.gpg ]]; then
    gpg --batch --no-options --homedir "$tmp" --dearmor -o "$tmp/keyring" "$tmp/download"
  else
    mv -- "$tmp/download" "$tmp/keyring"
  fi
  chmod 0644 "$tmp/keyring"
  ln -T -- "$tmp/keyring" "$path"
)

ambiente_install_file() (
  local path="$1" tmp
  shift
  ambiente_existing_matches "$path" "$@"
  [[ ! -e "$path" ]] || exit 0
  install -d -m 0755 "$(dirname "$path")"
  tmp="$(mktemp "${path}.mso.XXXXXX")"
  trap 'rm -f -- "$tmp"' EXIT
  "$@" > "$tmp"
  chmod 0644 "$tmp"
  ln -T -- "$tmp" "$path"
)

ambiente_install_docker() {
  local mode="$1"
  local packages=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
  ambiente_install_key "$docker_key" "$docker_repo/gpg" 9DC858229FC7DD38854AE2D88D81803C0EBFCD88
  ambiente_install_file "$docker_source" ambiente_docker_source
  ambiente_apt -o APT::Update::Error-Mode=any update
  if [[ "$mode" == rootless ]]; then
    packages+=(docker-ce-rootless-extras dbus-user-session uidmap slirp4netns fuse-overlayfs)
  fi
  ambiente_with_policy ambiente_apt install -y --no-install-recommends "${packages[@]}"
  if [[ "$mode" == rootless ]]; then
    systemctl disable --now docker.service docker.socket
  else
    dockerd --validate --config-file <(ambiente_docker_config)
    ambiente_install_file "$docker_config" ambiente_docker_config
    systemctl enable --now docker.service
  fi
}

ambiente_setup_rootless_user() {
  loginctl enable-linger "$rootless_user"
  systemctl start "user@${rootless_uid}.service"
  local user_env=(
    "HOME=$rootless_home" "XDG_RUNTIME_DIR=/run/user/$rootless_uid"
    "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$rootless_uid/bus"
  )
  if [[ ! -e "$rootless_home/.config/systemd/user/docker.service" ]]; then
    runuser -u "$rootless_user" -- env "${user_env[@]}" dockerd-rootless-setuptool.sh install
  fi
  runuser -u "$rootless_user" -- env "${user_env[@]}" systemctl --user enable --now docker
}

ambiente_install_host_data_packages() {
  local profile="$1"
  ambiente_install_key "$pgdg_key" https://www.postgresql.org/media/keys/ACCC4CF8.asc B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8
  ambiente_install_key "$redis_key" https://packages.redis.io/gpg 54318FA4052D1E61A6B6F7BB5F4349D6BF53AA0C
  ambiente_install_file "$pgdg_source" ambiente_pgdg_source
  ambiente_install_file "$redis_source" ambiente_redis_source
  ambiente_apt -o APT::Update::Error-Mode=any update
  ambiente_check_data "$profile"
  ambiente_install_file "$data_owner" printf '%s\n' "$profile"
  ambiente_with_policy ambiente_apt install -y --no-install-recommends postgresql-18 postgresql-client-18 redis
  if [[ "$profile" == dev ]]; then
    systemctl disable postgresql.service postgresql@18-main.service redis-server.service
  fi
}

ambiente_check_postgres_config() {
  local setting name value
  local postgres=(runuser -u postgres -- /usr/lib/postgresql/18/bin/postgres
    -D /var/lib/postgresql/18/main -c config_file=/etc/postgresql/18/main/postgresql.conf)
  for setting in 'listen_addresses 127.0.0.1' 'port 15432' 'password_encryption scram-sha-256'; do
    read -r name value <<< "$setting"
    [[ "$("${postgres[@]}" -C "$name")" == "$value" ]] ||
      ambiente_fail "PostgreSQL: configuração efetiva divergente em $name."
  done
}

ambiente_configure_redis() (
  local conf="$1" tmp
  tmp="$(mktemp "${conf}.mso.XXXXXX")"
  trap 'rm -f -- "$tmp"' EXIT
  awk '
    $0 == "# MSO staging: loopback only until private access is approved." { next }
    $0 == "# MSO: Redis restrito a loopback." { next }
    tolower($1) ~ /^(bind|port|protected-mode)$/ { next }
    { print }
  ' "$conf" > "$tmp"
  cat >> "$tmp" <<'EOF'
# MSO: Redis restrito a loopback.
bind 127.0.0.1 -::1
port 16379
protected-mode yes
EOF
  chown --reference="$conf" "$tmp"
  chmod --reference="$conf" "$tmp"
  mv -T -- "$tmp" "$conf"
)

ambiente_check_staging_listeners() {
  local listeners
  listeners="$(ss -Hlntp)"
  awk '
    /"postgres"/ || /"redis-server"/ {
      if ($4 == "127.0.0.1:15432" && /"postgres"/) pg=1
      else if ($4 == "127.0.0.1:16379" && /"redis-server"/) redis=1
      else if ($4 != "[::1]:16379" || !/"redis-server"/) bad=1
    }
    END { exit !(pg && redis && !bad) }
  ' <<< "$listeners" || ambiente_fail 'listeners PostgreSQL/Redis divergentes da política de loopback.'
}

ambiente_configure_staging_data() {
  local pg_conf=/etc/postgresql/18/main/postgresql.conf
  local redis_conf=/etc/redis/redis.conf
  local ready
  [[ -f "$pg_conf" && -f "$redis_conf" ]] || ambiente_fail 'configuração do PostgreSQL 18 ou Redis ausente.'
  if ! systemctl is-active --quiet postgresql@18-main.service; then
    [[ -e "$pg_conf.pre-mso-staging" ]] || cp -a -- "$pg_conf" "$pg_conf.pre-mso-staging"
    pg_conftool 18 main set listen_addresses "'127.0.0.1'"
    pg_conftool 18 main set port 15432
    pg_conftool 18 main set password_encryption scram-sha-256
  fi
  ambiente_check_postgres_config
  if ! systemctl is-active --quiet redis-server.service; then
    [[ -e "$redis_conf.pre-mso-staging" ]] || cp -a -- "$redis_conf" "$redis_conf.pre-mso-staging"
    if awk 'tolower($1) == "include" || (tolower($1) == "tls-port" && $2 != 0) { found=1 } END { exit !found }' "$redis_conf"; then
      ambiente_fail 'Redis tem includes ou porta TLS personalizada. Revise os listeners antes de iniciar.'
    fi
    ambiente_configure_redis ""
  fi
  systemctl enable postgresql.service
  systemctl enable --now postgresql@18-main.service redis-server.service
  for ready in {1..30}; do
    if pg_isready -h 127.0.0.1 -p 15432 >/dev/null 2>&1 &&
       [[ "$(redis-cli -h 127.0.0.1 -p 16379 ping 2>/dev/null)" == PONG ]]; then
      ambiente_check_staging_listeners
      local live
      live="$(runuser -u postgres -- psql -XAt -p 15432 -d template1 -v ON_ERROR_STOP=1 \
        -c 'SHOW listen_addresses' -c 'SHOW password_encryption')"
      [[ "$live" == $'127.0.0.1\nscram-sha-256' ]] ||
        ambiente_fail 'PostgreSQL ativo com configuração efetiva divergente.'
      return 0
    fi
    if [[ "$ready" -lt 30 ]]; then sleep 1; fi
  done
  ambiente_fail 'PostgreSQL/Redis não responderam nas portas configuradas.'
}
