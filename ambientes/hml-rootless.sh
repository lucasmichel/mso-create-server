#!/usr/bin/env bash
# Funções do perfil privado, executadas pelo operador administrativo.
readonly hml_user=mso-cerebro-hml
readonly hml_home=/home/mso-cerebro-hml

hml_check_account() {
  local account groups
  account="$(getent passwd "$hml_user")" || ambiente_fail "conta $hml_user inexistente."
  IFS=: read -r _ _ hml_uid _ _ hml_actual_home _ <<< "$account"
  [[ "$hml_actual_home" == "$hml_home" && -d "$hml_home" && ! -L "$hml_home" ]] ||
    ambiente_fail "diretório pessoal incompatível em $hml_user."
  [[ "$hml_uid" =~ ^[0-9]+$ && "$hml_uid" -ge 1000 ]] ||
    ambiente_fail "UID inválido em $hml_user."
  [[ "$(stat -c %u -- "$hml_home")" == "$hml_uid" ]] ||
    ambiente_fail "diretório pessoal não pertence a $hml_user."
  groups="$(id -Gn "$hml_user")"
  [[ "$groups" == "$hml_user" ]] || ambiente_fail "retire grupos adicionais de $hml_user antes de continuar."
  local MSO_USER="$hml_user"
  ambiente_rootless_user
}

hml_as_user() {
  setpriv --reuid "$hml_uid" --regid "$(id -g "$hml_user")" --init-groups env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$hml_home" \
    "XDG_RUNTIME_DIR=/run/user/$hml_uid" "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$hml_uid/bus" \
    bash -s -- "$1" < "$SCRIPT_DIR/ambientes/hml-usuario.sh"
}

hml_preflight() {
  [[ "$EUID" == 0 ]] || ambiente_fail 'use sudo para verificar o perfil privado.'
  if systemctl is-active --quiet docker.service || systemctl is-active --quiet docker.socket; then
    ambiente_fail 'Docker rootful está ativo; preserve o serviço existente e use um host descartável ou novo.'
  fi
  if getent passwd "$hml_user" >/dev/null; then
    hml_check_account
    hml_as_user check
  elif [[ -e "$hml_home" || -L "$hml_home" ]] || getent group "$hml_user" >/dev/null; then
    ambiente_fail "restos de conta/grupo sem proprietário confirmado: $hml_user."
  fi
  ambiente_check_source "$pgdg_source" apt.postgresql.org ambiente_pgdg_source
  ambiente_check_source "$redis_source" packages.redis.io ambiente_redis_source
  ambiente_check_repo "$pgdg_repo" resolute-pgdg
  ambiente_check_repo "$redis_repo" resolute
}

hml_setup_account() {
  if ! getent passwd "$hml_user" >/dev/null; then
    useradd --create-home --home-dir "$hml_home" --user-group --shell /bin/bash "$hml_user"
  fi
  hml_check_account
}

hml_install_data_packages() {
  local install_pg=false install_redis=false unit
  if [[ ! -x /usr/lib/postgresql/18/bin/postgres || ! -x /usr/lib/postgresql/18/bin/psql ]]; then
    install_pg=true
  fi
  if ! command -v redis-server >/dev/null || ! command -v redis-cli >/dev/null; then
    install_redis=true
  fi
  if ! "$install_pg" && ! "$install_redis"; then return; fi
  local packages=()
  if "$install_pg"; then
    local clusters units
    clusters="$(find /etc/postgresql -name postgresql.conf -print -quit 2>/dev/null || true)"
    units="$(systemctl list-units --type=service --state=active --no-legend 'postgresql@*.service')"
    [[ -z "$clusters" && -z "$units" ]] && ! systemctl is-active --quiet postgresql.service ||
      ambiente_fail 'PostgreSQL existente sem os binários esperados; não será alterado pelo bootstrap.'
    ambiente_install_key "$pgdg_key" https://www.postgresql.org/media/keys/ACCC4CF8.asc B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8
    ambiente_install_file "$pgdg_source" ambiente_pgdg_source
    packages+=(postgresql-18 postgresql-client-18)
  fi
  if "$install_redis"; then
    [[ ! -e /etc/redis/redis.conf && ! -d /var/lib/redis ]] && ! systemctl is-active --quiet redis-server.service ||
      ambiente_fail 'Redis existente sem os binários esperados; não será alterado pelo bootstrap.'
    ambiente_install_key "$redis_key" https://packages.redis.io/gpg 54318FA4052D1E61A6B6F7BB5F4349D6BF53AA0C
    ambiente_install_file "$redis_source" ambiente_redis_source
    packages+=(redis)
  fi
  ambiente_apt -o APT::Update::Error-Mode=any update
  ambiente_with_policy ambiente_apt install -y --no-install-recommends "${packages[@]}"
  # As unidades recém-instaladas para o sistema não fazem parte da prévia.
  if "$install_pg"; then
    units="$(systemctl list-units --type=service --state=active --no-legend 'postgresql@*.service')"
    [[ -z "$units" ]] && ! systemctl is-active --quiet postgresql.service ||
      ambiente_fail 'serviço PostgreSQL de sistema iniciou inesperadamente; revise antes de prosseguir.'
    systemctl disable postgresql.service
    for unit in $(systemctl list-unit-files --no-legend 'postgresql@18-*.service' | awk '{print $1}'); do
      systemctl disable "$unit"
    done
    if [[ -f /etc/postgresql/18/main/start.conf ]]; then
      # O cluster main foi criado nesta instalação (nenhum cluster no pré-voo).
      printf '# Cluster de distribuição: prévia MSO usa cluster próprio.\nmanual\n' > /etc/postgresql/18/main/start.conf
      systemctl daemon-reload
    fi
  fi
  if "$install_redis"; then
    ! systemctl is-active --quiet redis-server.service ||
      ambiente_fail 'serviço Redis de sistema iniciou inesperadamente; revise antes de prosseguir.'
    systemctl disable redis-server.service
  fi
}
