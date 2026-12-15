#!/usr/bin/env bash
# Executado pelo entrypoint, já na conta não privilegiada da prévia.
set -Eeuo pipefail
umask 077
readonly home=/home/mso-cerebro-hml
readonly state="$home/state" pg=/usr/lib/postgresql/18/bin
readonly who=mso-cerebro-hml db=mso_hml_cerebro version=mso-hml-bootstrap-v1
readonly units="$home/.config/systemd/user"
readonly marker="$state/.mso-bootstrap-v1" done_file="$state/.mso-bootstrap-complete"
readonly pg_socket="$state/run/postgres" redis_socket="$state/run/redis/redis.sock"
[[ "$(id -un)" == "$who" && "$HOME" == "$home" ]] || { printf 'Conta HML inválida.\n' >&2; exit 1; }

fail() { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

private_file() {
  local f="$1"
  [[ -f "$f" && -O "$f" && ! -L "$f" && "$(stat -c %a -- "$f")" == 600 ]] ||
    fail "arquivo privado inválido: $f"
}

private_dir() {
  local path="$1"
  [[ ! -L "$path" ]] || fail "link inesperado: $path"
  [[ ! -e "$path" ]] && mkdir -m 700 -- "$path"
  [[ -d "$path" && -O "$path" && "$(stat -c %a -- "$path")" == 700 ]] ||
    fail "diretório privado inválido: $path"
}

managed_file() (
  local f="$1" tmp
  shift
  [[ ! -L "$f" ]] || fail "link inesperado: $f"
  if [[ -e "$f" ]]; then
    private_file "$f"
    cmp -s -- "$f" <("$@") || fail "configuração divergente: $f"
    exit 0
  fi
  tmp="$(mktemp -- "$f.mso.XXXXXX")"
  trap 'rm -f -- "$tmp"' EXIT
  "$@" > "$tmp"
  ln -T -- "$tmp" "$f"
)

if_new() (
  local f="$1" tmp
  shift
  [[ ! -L "$f" ]] || fail "link inesperado: $f"
  if [[ -e "$f" ]]; then private_file "$f"; exit 0; fi
  tmp="$(mktemp -- "$f.mso.XXXXXX")"
  trap 'rm -f -- "$tmp"' EXIT
  "$@" > "$tmp"
  [[ -s "$tmp" ]] || fail "não foi possível gerar $f"
  ln -T -- "$tmp" "$f"
)

check() {
  local path
  for path in "$home/.config" "$home/.config/systemd" "$units" "$state"; do
    [[ ! -L "$path" ]] && { [[ ! -e "$path" ]] || [[ -d "$path" && -O "$path" ]]; } ||
      fail "diretório não pertence à conta dedicada: $path"
  done
  if [[ -e "$state" || -e "$units/docker.service" || -L "$units/docker.service" ]]; then
    [[ -d "$state" && "$(stat -c %a -- "$state")" == 700 ]] || fail 'state existe sem proteção esperada.'
    private_file "$marker"
    [[ "$(cat -- "$marker")" == "$version" ]] || fail 'estado preexistente não pertence a este bootstrap.'
  fi
}

prepare() {
  check
  if [[ ! -d "$state" ]]; then
    private_dir "$state"
    managed_file "$marker" printf '%s\n' "$version"
  fi
}

secret_value() {
  local val
  val="$(sed -n "s/^$1=//p" "$state/api.env")"
  [[ "$val" =~ ^[[:xdigit:]]{64}$ && "$val" == "${val,,}" ]] || fail "formato inválido: $1."
  printf '%s' "$val"
}

api_contents() {
  local app_pass db_pass redis_pass
  app_pass="$(openssl rand -base64 32)"
  db_pass="$(openssl rand -hex 32)"
  redis_pass="$(openssl rand -hex 32)"
  cat <<EOF
APP_NAME=MSO-Cerebro
APP_ENV=staging
APP_KEY=base64:$app_pass
APP_DEBUG=false
APP_URL=http://localhost:18089
APP_LOCALE=pt_BR
DB_CONNECTION=pgsql
DB_HOST=/run/mso/postgres
DB_PORT=15439
DB_DATABASE=mso_hml_cerebro
DB_USERNAME=mso_app
DB_PASSWORD=$db_pass
DB_SEARCH_PATH=cerebro,public
REDIS_CLIENT=phpredis
REDIS_HOST=/run/mso/redis/redis.sock
REDIS_PORT=0
REDIS_USERNAME=mso_app
REDIS_PASSWORD=$redis_pass
REDIS_DB=0
REDIS_CACHE_DB=1
CACHE_STORE=redis
SESSION_DRIVER=redis
SESSION_SECURE_COOKIE=false
QUEUE_CONNECTION=redis
MAIL_MAILER=array
LOG_CHANNEL=stderr
LOG_LEVEL=info
OTEL_ENABLED=false
JWT_ALGO=RS256
JWT_ISSUER=cerebro-api-hml
JWT_AUDIENCE=cerebro-api-hml
JWT_KID=hml-v1
JWT_PRIVATE_KEY_PATH=/jwt/private.pem
JWT_PUBLIC_KEY_PATH=/jwt/public.pem
JWT_REFRESH_COOKIE_SECURE=false
EOF
}

front_contents() {
  local secret
  secret="$(openssl rand -hex 32)"
  printf 'SESSION_COOKIE_SECRET=%s\n' "$secret"
}

probe_contents() {
  local one two
  one="$(openssl rand -hex 24)"
  two="$(openssl rand -hex 24)"
  printf '[{"email":"gestor-1-hml@example.test","password":"%s"},{"email":"gestor-2-hml@example.test","password":"%s"}]\n' "$one" "$two"
}

pg_hba() {
  cat <<'EOF'
local all             mso-cerebro-hml peer
local mso_hml_cerebro mso_app         scram-sha-256
local all             all             reject
EOF
}

pg_unit() {
  cat <<'EOF'
[Unit]
Description=PostgreSQL 18 da prévia privada do Cérebro MSO
[Service]
Type=simple
ExecStart=/usr/lib/postgresql/18/bin/postgres -D %h/state/postgres -c listen_addresses= -c port=15439 -c unix_socket_directories=%h/state/run/postgres -c unix_socket_permissions=0700 -c password_encryption=scram-sha-256 -c hba_file=%h/state/pg_hba.conf
KillSignal=SIGINT
Restart=on-failure
[Install]
WantedBy=default.target
EOF
}

redis_unit() {
  cat <<'EOF'
[Unit]
Description=Redis da prévia privada do Cérebro MSO
[Service]
Type=simple
ExecStart=/usr/bin/redis-server %h/state/redis.conf
Restart=on-failure
[Install]
WantedBy=default.target
EOF
}

redis_config() {
  cat <<EOF
port 0
tls-port 0
protected-mode yes
unixsocket $redis_socket
unixsocketperm 700
daemonize no
supervised no
dir $state/redis
appendonly yes
aclfile $state/redis.acl
EOF
}

redis_acl() {
  local hash
  hash="$(printf '%s' "$redis_pass" | sha256sum)"
  printf 'user default off\nuser mso_app on #%s ~* &* +@all -@dangerous -keys\n' "${hash%% *}"
}

admin() {
  "$pg/psql" -wXqAt -v ON_ERROR_STOP=1 -h "$pg_socket" -p 15439 -U "$who" "$@"
}

docker_info() {
  docker --host "unix://$XDG_RUNTIME_DIR/docker.sock" info --format '{{range .SecurityOptions}}{{println .}}{{end}}'
}

app_pg() {
  PGPASSWORD="$(secret_value DB_PASSWORD)" "$pg/psql" -wXqAt -v ON_ERROR_STOP=1 \
    -h "$pg_socket" -p 15439 -U mso_app -d "$db" "$@"
}

app_redis() {
  REDISCLI_AUTH="$(secret_value REDIS_PASSWORD)" redis-cli --raw -s "$redis_socket" --user mso_app "$@" 2>&1
}

runtime_files() {
  local path
  for path in api.env front.env probe-credentials.json jwt/private.pem jwt/public.pem pg_hba.conf redis.conf redis.acl; do
    private_file "$state/$path"
    [[ -s "$state/$path" ]] || fail "arquivo vazio: $path"
  done
}

verify() {
  check
  runtime_files
  local service
  for service in docker mso-hml-postgres mso-hml-redis; do
    systemctl --user is-active --quiet "$service.service" || fail "serviço do usuário inativo: $service"
  done
  docker_info | grep -Fxq name=rootless || fail 'daemon Docker dedicado não está rootless.'
  docker --host "unix://$XDG_RUNTIME_DIR/docker.sock" compose version >/dev/null
  [[ -S "$pg_socket/.s.PGSQL.15439" && -S "$redis_socket" ]] || fail 'sockets privados ausentes.'
  [[ "$(stat -c '%a:%u' -- "$pg_socket/.s.PGSQL.15439")" == "700:$(id -u)" &&
     "$(stat -c '%a:%u' -- "$redis_socket")" == "700:$(id -u)" ]] ||
    fail 'sockets devem ser 0700 e pertencer à conta dedicada.'
  [[ "$(admin -d postgres -c 'SHOW listen_addresses' -c 'SHOW password_encryption')" == $'\nscram-sha-256' ]] ||
    fail 'PostgreSQL deve estar sem TCP e com SCRAM.'
  [[ "$(app_pg -c "SELECT current_user = 'mso_app' AND NOT (rolsuper OR rolcreaterole OR rolcreatedb OR rolbypassrls OR rolreplication) FROM pg_roles WHERE rolname=current_user")" == t ]] ||
    fail 'role PostgreSQL de aplicação inválida.'
  [[ "$(app_redis PING)" == PONG ]] || fail 'Redis não autenticou com ACL nomeada.'
  [[ "$(redis-cli --raw -s "$redis_socket" PING 2>&1)" == *NOAUTH* ]] || fail 'Redis aceitou tráfego sem ACL.'
  [[ "$(app_redis KEYS '__mso_bootstrap_no_scan__')" == *NOPERM* ]] || fail 'Redis autorizou KEYS.'
  printf 'Aceite da prévia: Docker rootless, PostgreSQL 18/SCRAM e Redis ACL somente por sockets privados.\n'
}

configure() {
  check
  local path db_pass redis_pass
  if [[ -e "$done_file" || -L "$done_file" ]]; then
    private_file "$done_file"
    runtime_files
    [[ -f "$state/postgres/PG_VERSION" && -d "$state/redis" ]] ||
      fail 'dados da prévia não encontrados; restaure o backup em vez de reinicializar.'
  fi
  for path in "$state/run" "$pg_socket" "$state/run/redis" "$state/jwt" "$state/redis"; do
    private_dir "$path"
  done
  for path in "$home/.config" "$home/.config/systemd" "$units"; do
    [[ -d "$path" ]] || mkdir -m 700 -- "$path"
    [[ -d "$path" && -O "$path" && ! -L "$path" ]] || fail "diretório inválido: $path"
  done
  if_new "$state/api.env" api_contents
  if_new "$state/front.env" front_contents
  if_new "$state/probe-credentials.json" probe_contents
  [[ ! -e "$state/jwt/public.pem" || -f "$state/jwt/private.pem" ]] || fail 'faltou a chave privada JWT.'
  if_new "$state/jwt/private.pem" openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:3072
  managed_file "$state/jwt/public.pem" openssl pkey -in "$state/jwt/private.pem" -pubout
  managed_file "$state/pg_hba.conf" pg_hba
  redis_pass="$(secret_value REDIS_PASSWORD)"
  managed_file "$state/redis.conf" redis_config
  managed_file "$state/redis.acl" redis_acl
  unset redis_pass
  managed_file "$units/mso-hml-postgres.service" pg_unit
  managed_file "$units/mso-hml-redis.service" redis_unit
  if [[ ! -e "$state/postgres" && ! -L "$state/postgres" ]]; then
    "$pg/initdb" -D "$state/postgres" -U "$who" --encoding=UTF8 --locale=C.UTF-8 --auth-local=peer --auth-host=reject >/dev/null
  fi
  private_dir "$state/postgres"
  [[ ! -L "$state/postgres/PG_VERSION" && "$(cat "$state/postgres/PG_VERSION")" == 18 ]] ||
    fail 'cluster PostgreSQL inválido ou incompleto; não será recriado.'
  systemctl --user daemon-reload
  systemctl --user enable --now mso-hml-postgres.service mso-hml-redis.service
  local n
  for n in {1..30}; do
    if "$pg/pg_isready" -q -h "$pg_socket" -p 15439; then break; fi
    sleep 1
  done
  [[ "$(admin -d postgres -c 'SELECT 1')" == 1 ]] || fail 'PostgreSQL privado não respondeu.'
  db_pass="$(secret_value DB_PASSWORD)"
  MSO_HML_DB_PASSWORD="$db_pass" admin -d postgres <<'SQL'
\getenv app_password MSO_HML_DB_PASSWORD
SELECT format('CREATE ROLE mso_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L', :'app_password')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'mso_app')
\gexec
SELECT 'CREATE DATABASE mso_hml_cerebro'
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'mso_hml_cerebro')
\gexec
SQL
  unset db_pass
  verify
  managed_file "$done_file" printf '%s\n' "$version"
}

case "${1:-}" in
  check|prepare|configure|verify) "$1" ;;
  *) fail 'ação de bootstrap inválida.' ;;
esac
