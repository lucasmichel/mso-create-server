import datetime as dt
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("weekly", ROOT / "manutencao/weekly.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


gate_spec = importlib.util.spec_from_file_location("deploy_allowed", ROOT / "manutencao/deploy-allowed.py")
gate = importlib.util.module_from_spec(gate_spec)
gate_spec.loader.exec_module(gate)


class GateTests(unittest.TestCase):
    def test_missing_unsafe_and_any_marker_fail_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp) / "gate"
            with self.assertRaises(FileNotFoundError):
                gate.check_gate(directory, owner=os.getuid())
            directory.mkdir(mode=0o755)
            gate.check_gate(directory, owner=os.getuid())
            marker = directory / gate.MARKER
            marker.touch()
            with self.assertRaises(ValueError):
                gate.check_gate(directory, owner=os.getuid())
            marker.unlink()
            marker.symlink_to(directory / "nonexistent")
            with self.assertRaises(ValueError):
                gate.check_gate(directory, owner=os.getuid())
            marker.unlink()
            directory.chmod(0o777)
            with self.assertRaises(ValueError):
                gate.check_gate(directory, owner=os.getuid())


def config():
    cfg = json.loads((ROOT / "manutencao/hml.example.json").read_text())
    cfg["deployment_interlock_confirmed"] = True
    cfg["reboot_enabled"] = True
    return cfg


class ConfigTests(unittest.TestCase):
    def test_example_declines_interlock_and_reboot(self):
        cfg = m.validate_config(json.loads((ROOT / "manutencao/hml.example.json").read_text()))
        self.assertFalse(cfg["deployment_interlock_confirmed"])
        self.assertFalse(cfg["reboot_enabled"])
        with self.assertRaises(m.MaintenanceError):
            with m.deploy_guard(cfg):
                self.fail("interlock não validado")

    def test_rejects_dev_missing_checks_and_nested_credentials(self):
        for change in (lambda c: c.update(profile="dev"),
                       lambda c: c.update(deploy_locks=[]),
                       lambda c: c["http_checks"].pop(),
                       lambda c: c["http_checks"][0].update(url="https://u:p@example.test"),
                       lambda c: c["http_checks"][0].update(url="https://example.test/?token=x"),
                       lambda c: c["http_checks"][1].update(status=200)):
            c = config()
            change(c)
            with self.subTest(c=c["profile"]), self.assertRaises(m.MaintenanceError):
                m.validate_config(c)

    def test_weekly_window_recife(self):
        fri = dt.datetime(2026, 12, 25, 23, 59, tzinfo=m.TZ)
        sat = fri + dt.timedelta(minutes=1)
        self.assertFalse(m.in_window(fri, start=True))
        self.assertTrue(m.in_window(sat, start=True))
        self.assertFalse(m.in_window(sat + dt.timedelta(minutes=15), start=True))
        self.assertTrue(m.in_window(sat + dt.timedelta(minutes=119)))
        self.assertFalse(m.in_window(sat + dt.timedelta(hours=2)))

    def test_real_file_lock_contention_missing_and_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            provision = Path(tmp) / "provision.lock"
            deploy = Path(tmp) / "deploy.lock"
            deploy.touch()
            c = config()
            c["deploy_locks"] = [str(deploy)]
            with patch.object(m, "PROVISION_LOCK", provision):
                with deploy.open() as f:
                    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    with self.assertRaises(m.MaintenanceError):
                        with m.deploy_guard(c):
                            self.fail("deploy ativo")
                with m.deploy_guard(c):
                    with deploy.open() as f:
                        with self.assertRaises(BlockingIOError):
                            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                with deploy.open() as f:
                    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                deploy.unlink()
                with self.assertRaises(m.MaintenanceError):
                    with m.deploy_guard(c):
                        self.fail("lock inexistente")

    def test_all_deploy_locks_are_reserved_and_partial_failure_releases_them(self):
        with tempfile.TemporaryDirectory() as tmp:
            provision = Path(tmp) / "provision.lock"
            cerebro = Path(tmp) / "cerebro.lock"
            landing = Path(tmp) / "landing.lock"
            cerebro.touch()
            landing.touch()
            c = config()
            c["deploy_locks"] = [str(cerebro), str(landing)]
            with patch.object(m, "PROVISION_LOCK", provision):
                with landing.open() as active:
                    fcntl.flock(active, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    with self.assertRaises(m.MaintenanceError):
                        with m.deploy_guard(c):
                            self.fail("landing ativa")
                    with cerebro.open() as f:
                        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                with m.deploy_guard(c):
                    for lock in (cerebro, landing, provision):
                        with lock.open() as f, self.assertRaises(BlockingIOError):
                            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_health_checks_restart_policies_and_http_contract(self):
        c = config()
        c["docker_groups"] = [{"user": None, "services": ["docker.service"],
                                "containers": ["mso-example"]}]
        def fake(args, **kwargs):
            if "inspect" in args:
                return "running healthy unless-stopped"
            if args[0] == "curl":
                return "401" if args[-1].endswith("/gerencia/api/parametros") else "200"
            return ""
        with patch.object(m, "command", side_effect=fake):
            m.verify_health(c)
        def no_restart(args, **kwargs):
            if "inspect" in args:
                return "running healthy no"
            return fake(args, **kwargs)
        with patch.object(m, "command", side_effect=no_restart), self.assertRaises(m.MaintenanceError):
            m.verify_health(c)
        def wrong_api(args, **kwargs):
            if args[0] == "curl":
                return "200"
            return fake(args, **kwargs)
        with patch.object(m, "command", side_effect=wrong_api), self.assertRaises(m.MaintenanceError):
            m.verify_health(c)

    def test_real_apt_config_and_reject_other_origins(self):
        data = subprocess.check_output(["apt-config", "-c", str(ROOT / "manutencao/99zz-mso-weekly-security"), "dump"], text=True)
        with patch.object(m, "command", return_value=data):
            m.verify_policy()
        for suffix in ('Unattended-Upgrade::Allowed-Origins:: "Ubuntu:resolute-updates";\n',
                       'Unattended-Upgrade::Origins-Pattern:: "origin=Other";\n'):
            with patch.object(m, "command", return_value=data + suffix), self.assertRaises(m.MaintenanceError):
                m.verify_policy()
        with patch.object(m, "command", return_value=data.replace('Automatic-Reboot "false"', 'Automatic-Reboot "true"')), self.assertRaises(m.MaintenanceError):
            m.verify_policy()


class RunTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.tmp = Path(self.temp.name)
        self.c = config()
        lock = self.tmp / "deploy.lock"
        lock.touch()
        self.c["deploy_locks"] = [str(lock)]
        self.need = self.tmp / "need"
        self.pending = self.tmp / "pending.json"
        for key, value in {
            "PROVISION_LOCK": self.tmp / "provision.lock", "REBOOT_REQUIRED": self.need,
            "PENDING": self.pending, "STATE": self.tmp,
            "now": Mock(return_value=dt.datetime(2026, 12, 26, 0, 0, tzinfo=m.TZ)),
            "verify_os": Mock(), "verify_policy": Mock(), "verify_health": Mock(),
            "command": Mock(return_value=""), "boot_id": Mock(return_value="before"),
        }.items():
            p = patch.object(m, key, value)
            p.start()
            self.addCleanup(p.stop)

    def calls(self):
        return [call.args[0] for call in m.command.call_args_list]

    def test_success_without_reboot(self):
        m.run_weekly(self.c)
        self.assertEqual(self.calls(), [
            ["apt-get", "-o", "APT::Update::Error-Mode=any", "update"],
            ["unattended-upgrade", "--dry-run"],
            ["unattended-upgrade"],
            ["dpkg", "--audit"],
        ])
        self.assertEqual(m.verify_health.call_count, 2)
        self.assertFalse(self.pending.exists())

    def test_health_rejected_before_apt(self):
        m.verify_health.side_effect = m.MaintenanceError("unhealthy")
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        m.command.assert_not_called()

    def test_failed_update_never_reboots(self):
        self.need.touch()
        def fail(args, **kwargs):
            if args == ["unattended-upgrade"]:
                raise m.MaintenanceError("APT falhou")
            return ""
        m.command.side_effect = fail
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        self.assertNotIn(["systemctl", "reboot"], self.calls())
        self.assertFalse(self.pending.exists())

    def test_reboot_and_postboot_validation(self):
        self.need.touch()
        m.run_weekly(self.c)
        self.assertEqual(self.calls()[-1], ["systemctl", "reboot"])
        self.assertEqual(json.loads(self.pending.read_text())["boot_id"], "before")
        with self.assertRaises(m.MaintenanceError):
            m.post_boot(self.c)
        self.assertTrue(self.pending.exists())
        self.need.unlink()
        m.boot_id.return_value = "after"
        m.post_boot(self.c)
        self.assertFalse(self.pending.exists())

    def test_failed_reboot_keeps_publishers_inhibited_until_new_healthy_boot(self):
        self.need.touch()
        def fail_reboot(args, **kwargs):
            if args == ["systemctl", "reboot"]:
                raise m.MaintenanceError("reboot recusado")
            return ""
        m.command.side_effect = fail_reboot
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        self.assertTrue(self.pending.is_file())
        # Use the same marker filename contract as production.
        marker = self.tmp / gate.MARKER
        self.pending.rename(marker)
        m.PENDING = marker
        with self.assertRaises(ValueError):
            gate.check_gate(self.tmp, owner=os.getuid())
        with self.assertRaises(m.MaintenanceError):
            m.post_boot(self.c)
        self.need.unlink()
        m.boot_id.return_value = "new"
        m.post_boot(self.c)
        gate.check_gate(self.tmp, owner=os.getuid())

    def test_disabled_reboot_or_window_exceeded(self):
        self.need.touch()
        self.c["reboot_enabled"] = False
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        self.assertNotIn(["systemctl", "reboot"], self.calls())
        self.c["reboot_enabled"] = True
        m.now.side_effect = [dt.datetime(2026, 12, 26, 0, 0, tzinfo=m.TZ),
                             dt.datetime(2026, 12, 26, 2, 0, tzinfo=m.TZ)]
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        self.assertNotIn(["systemctl", "reboot"], self.calls())

    def test_postboot_failure_keeps_marker(self):
        self.pending.write_text(json.dumps({"boot_id": "before"}))
        m.boot_id.return_value = "after"
        m.verify_health.side_effect = m.MaintenanceError("serviço indisponível")
        with patch.object(m.time, "monotonic", side_effect=[0, 301]), self.assertRaises(m.MaintenanceError):
            m.post_boot(self.c)
        self.assertTrue(self.pending.exists())

    def test_pending_marker_created_before_lock_acquisition_blocks_apt(self):
        import contextlib

        @contextlib.contextmanager
        def guard(_cfg):
            self.pending.touch()
            yield

        with patch.object(m, "deploy_guard", guard), self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        m.command.assert_not_called()
        self.assertTrue(self.pending.exists())

    def test_pending_marker_blocks_next_update(self):
        self.pending.touch()
        with self.assertRaises(m.MaintenanceError):
            m.run_weekly(self.c)
        m.command.assert_not_called()


if __name__ == "__main__":
    unittest.main()
