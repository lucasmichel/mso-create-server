#!/usr/bin/env python3
"""Manutenção do host; nunca altera imagens, banco, aplicação ou DNS."""
import argparse
import contextlib
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import stat
import subprocess
import sys
import time
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo

CONFIG = Path("/etc/mso-maintenance/config.json")
STATE = Path("/var/lib/mso-maintenance-gate")
PENDING = STATE / "reboot-pending.json"
REBOOT_REQUIRED = Path("/run/reboot-required")
PROVISION_LOCK = Path("/run/lock/mso-provision.lock")
TZ = ZoneInfo("America/Recife")
REQUIRED = {"cerebro": 200, "api_anon": 401, "landing": 200, "grafana": 200}
NAME = re.compile(r"^[A-Za-z0-9_.@-]+$")
EXPECTED_ORIGIN = "origin=Ubuntu,archive=${distro_codename}-security"
APT_FLAGS = {
    "APT::Periodic::Unattended-Upgrade": "0",
    "APT::Get::AllowUnauthenticated": "false",
    "Acquire::AllowInsecureRepositories": "false",
    "Unattended-Upgrade::Automatic-Reboot": "false",
    "Unattended-Upgrade::Remove-Unused-Kernel-Packages": "false",
    "Unattended-Upgrade::Remove-New-Unused-Dependencies": "false",
    "Unattended-Upgrade::Remove-Unused-Dependencies": "false",
}


class MaintenanceError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise MaintenanceError(message)


def command(args, *, capture=True, timeout=30):
    try:
        return subprocess.run(args, check=True, text=True, timeout=timeout,
                              stdout=subprocess.PIPE if capture else None).stdout
    except (OSError, subprocess.SubprocessError) as exc:
        raise MaintenanceError(f"comando falhou: {args[0]} ({type(exc).__name__})") from exc


def now():
    return dt.datetime.now(TZ)


def in_window(value, *, start=False):
    return value.weekday() == 5 and (value.hour == 0 and value.minute < 15 if start else value.hour < 2)


def validate_config(cfg):
    require(isinstance(cfg, dict) and set(cfg) == {
        "profile", "reboot_enabled", "deployment_interlock_confirmed", "deploy_locks", "system_services",
        "docker_groups", "http_checks"
    }, "campos de configuração inválidos")
    require(cfg["profile"] in ("hml", "prd"), "somente VPS HML/PRD")
    require(type(cfg["reboot_enabled"]) is bool and type(cfg["deployment_interlock_confirmed"]) is bool, "flags devem ser booleanas")
    locks = cfg["deploy_locks"]
    require(isinstance(locks, list) and locks and len(set(locks)) == len(locks)
            and all(isinstance(p, str) and p.startswith("/") and p.endswith(".lock")
                    and ".." not in Path(p).parts and p != str(PROVISION_LOCK) for p in locks),
            "locks de deploy absolutos e explícitos obrigatórios")
    def names(values):
        return isinstance(values, list) and bool(values) and all(
            isinstance(n, str) and NAME.fullmatch(n) and not n.startswith("-") for n in values)
    require(names(cfg["system_services"]), "serviços systemd obrigatórios")
    groups = cfg["docker_groups"]
    require(isinstance(groups, list) and groups, "grupos Docker obrigatórios")
    for g in groups:
        require(isinstance(g, dict) and set(g) == {"user", "services", "containers"}
                and (g["user"] is None or (isinstance(g["user"], str) and NAME.fullmatch(g["user"])
                                          and not g["user"].startswith("-")))
                and names(g["services"]) and names(g["containers"]), "grupo Docker inválido")
    checks = cfg["http_checks"]
    require(isinstance(checks, list), "checks HTTP obrigatórios")
    observed = {}
    for c in checks:
        require(isinstance(c, dict) and set(c) == {"name", "url", "status"}, "check HTTP inválido")
        require(isinstance(c["name"], str) and c["name"] not in observed
                and type(c["status"]) is int and 100 <= c["status"] <= 599, "status HTTP inválido")
        require(isinstance(c["url"], str), "URL inválida")
        u = urlsplit(c["url"])
        require(u.scheme in ("http", "https") and u.hostname and not u.username and not u.password
                and not u.query and not u.fragment and not any(x.isspace() for x in c["url"]),
                "URL de healthcheck inválida ou contém credenciais/parâmetros")
        observed[c["name"]] = c["status"]
    require(all(observed.get(k) == v for k, v in REQUIRED.items()),
            "contrato mínimo de Cérebro/API/Landing/Grafana ausente")
    return cfg


def load_config():
    info = CONFIG.lstat()
    parent = CONFIG.parent.stat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o077
            and parent.st_uid == 0 and not parent.st_mode & 0o022,
            "configuração deve ser arquivo root:root 0600 em diretório protegido")
    return validate_config(json.loads(CONFIG.read_text()))


def verify_os():
    release = Path("/etc/os-release").read_text()
    require(re.search(r'^ID="?ubuntu"?$', release, re.M) and
            re.search(r'^VERSION_ID="?26\.04"?$', release, re.M), "Ubuntu 26.04 obrigatório")
    for path in ("/", "/var", "/boot"):
        require(shutil.disk_usage(path).free >= (256 if path == "/boot" else 2048) * 1024**2,
                f"espaço insuficiente em {path}")
        v = os.statvfs(path)
        require(v.f_favail >= 1000, f"inodes insuficientes em {path}")
    require(not command(["dpkg", "--audit"]).strip(), "dpkg tem pendências")
    require(not command(["who"]).strip(), "sessão humana ativa; manutenção adiada")


def verify_policy():
    cfg = command(["apt-config", "dump"])
    for key, value in APT_FLAGS.items():
        require(re.search(r'^' + re.escape(key) + r' "' + value + r'";$', cfg, re.M),
                f"política APT divergente: {key}")
    allowed = re.findall(r'^Unattended-Upgrade::Allowed-Origins:: "([^"]*)";$', cfg, re.M)
    patterns = re.findall(r'^Unattended-Upgrade::Origins-Pattern:: "([^"]*)";$', cfg, re.M)
    require(not allowed and patterns == [EXPECTED_ORIGIN]
            and not re.search(r'^Unattended-Upgrade::(?:Allowed-Origins|Origins-Pattern) "[^"]+";', cfg, re.M),
            "origens APT não restritas ao security Ubuntu")


@contextlib.contextmanager
def deploy_guard(cfg):
    require(cfg["deployment_interlock_confirmed"], "coordenação dos locks de todos os deploys ainda não comprovada")
    with contextlib.ExitStack() as stack:
        for path, create in [(PROVISION_LOCK, True)] + [(Path(p), False) for p in cfg["deploy_locks"]]:
            flags = os.O_CLOEXEC | os.O_NOFOLLOW | os.O_NONBLOCK
            flags |= (os.O_CREAT | os.O_RDWR) if create else os.O_RDONLY
            try:
                fd = os.open(path, flags, 0o600)
                stack.callback(os.close, fd)
                require(stat.S_ISREG(os.fstat(fd).st_mode), f"lock inválido: {path}")
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError as exc:
                raise MaintenanceError(f"lock indisponível ou deploy ativo: {path}") from exc
        yield


def verify_health(cfg):
    for service in cfg["system_services"]:
        command(["systemctl", "is-active", "--quiet", service])
        command(["systemctl", "is-enabled", "--quiet", service])
    for group in cfg["docker_groups"]:
        user = group["user"]
        prefix = []
        sock = "/run/docker.sock"
        if user is not None:
            uid = pwd.getpwnam(user).pw_uid
            require(uid >= 1000 and command(["loginctl", "show-user", user, "-p", "Linger", "--value"]).strip() == "yes",
                    f"linger ausente: {user}")
            prefix = ["runuser", "-u", user, "--", "env", f"XDG_RUNTIME_DIR=/run/user/{uid}",
                      f"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus"]
            sock = f"/run/user/{uid}/docker.sock"
        ctl = prefix + ["systemctl"] + (["--user"] if user is not None else [])
        for service in group["services"]:
            command(ctl + ["is-active", "--quiet", service])
            command(ctl + ["is-enabled", "--quiet", service])
        fmt = '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.HostConfig.RestartPolicy.Name}}'
        for name in group["containers"]:
            result = command(prefix + ["docker", "--host", f"unix://{sock}", "inspect", "--format", fmt, name]).strip().split()
            require(len(result) == 3 and result[0] == "running" and result[1] in ("healthy", "none")
                    and result[2] in ("always", "unless-stopped"), f"container sem saúde/reinício comprovados: {name}")
    for check in cfg["http_checks"]:
        actual = command(["curl", "-q", "--noproxy", "*", "--silent", "--show-error", "--max-time", "10",
                          "--output", "/dev/null", "--write-out", "%{http_code}", "--", check["url"]]).strip()
        require(actual == str(check["status"]), f"HTTP {check['name']} esperado {check['status']}, obtido {actual}")


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def write_pending():
    with PENDING.open("x") as f:
        os.fchmod(f.fileno(), 0o644)
        json.dump({"boot_id": boot_id(), "requested_at": now().isoformat()}, f)
        f.flush()
        os.fsync(f.fileno())
    fd = os.open(STATE, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def run_weekly(cfg):
    require(in_window(now(), start=True), "fora da janela de início, sábado 00h Recife")
    require(not os.path.lexists(PENDING), "validação de reboot anterior pendente")
    with deploy_guard(cfg):
        # Reavalie sob lock: outro executor pode ter criado o marcador entre o teste e a aquisição.
        require(not os.path.lexists(PENDING), "validação de reboot anterior pendente")
        verify_os()
        verify_policy()
        verify_health(cfg)
        command(["apt-get", "-o", "APT::Update::Error-Mode=any", "update"], capture=False, timeout=None)
        command(["unattended-upgrade", "--dry-run"], capture=False, timeout=None)
        command(["unattended-upgrade"], capture=False, timeout=None)
        require(not command(["dpkg", "--audit"]).strip(), "dpkg tem pendências após upgrade")
        verify_health(cfg)
        if not REBOOT_REQUIRED.exists():
            print("MSO_MAINTENANCE_OK sem reboot", flush=True)
            return
        require(cfg["reboot_enabled"], "reboot necessário; automático desativado nesta configuração")
        require(in_window(now()), "reboot necessário, mas janela encerrada")
        require(not command(["who"]).strip(), "reboot adiado: sessão humana ativa")
        write_pending()
        print("MSO_MAINTENANCE_REBOOT_PENDING", flush=True)
        command(["systemctl", "reboot"])


def post_boot(cfg):
    if not os.path.lexists(PENDING):
        return
    with deploy_guard(cfg):
        require(stat.S_ISREG(PENDING.lstat().st_mode), "marcador de reboot inválido")
        marker = json.loads(PENDING.read_text())
        require(marker["boot_id"] != boot_id(), "novo boot ainda não comprovado")
        deadline = time.monotonic() + 300
        while True:
            try:
                require(not REBOOT_REQUIRED.exists(), "reboot ainda pendente")
                verify_health(cfg)
                break
            except MaintenanceError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(5)
        PENDING.unlink()
        fd = os.open(STATE, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
        print("MSO_MAINTENANCE_POSTBOOT_OK", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    # Os modos são opções longas, mas são mutuamente exclusivos.
    modes = parser.add_mutually_exclusive_group(required=True)
    for arg in ("check", "check-policy", "run", "post-boot"):
        modes.add_argument("--" + arg, dest="action", action="store_const", const=arg)
    args = parser.parse_args()
    require(os.geteuid() == 0, "execute no host com sudo")
    cfg = load_config()
    info = STATE.lstat()
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o022,
            "diretório do bloqueio de reboot ausente ou inválido")
    if args.action == "run":
        run_weekly(cfg)
    elif args.action == "post-boot":
        post_boot(cfg)
    elif args.action == "check-policy":
        verify_policy()
    else:
        with deploy_guard(cfg):
            require(not os.path.lexists(PENDING), "validação de reboot anterior pendente")
            verify_health(cfg)
        print("MSO_MAINTENANCE_CHECK_OK (sem instalar patches ou reiniciar)")


if __name__ == "__main__":
    try:
        main()
    except (MaintenanceError, ValueError, OSError, KeyError, TypeError) as exc:
        print(f"MSO_MAINTENANCE_FAILED: {exc}", file=sys.stderr, flush=True)
        sys.exit(1)
