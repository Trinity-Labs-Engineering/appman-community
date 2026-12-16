from importlib.util import module_from_spec, spec_from_file_location
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch


APPMAN = Path(__file__).resolve().parents[1]
spec = spec_from_file_location("package_policy", APPMAN / "bin/package_policy.py")
policy = module_from_spec(spec)
spec.loader.exec_module(policy)


class DataPackages(unittest.TestCase):
    def test_device_policy_must_succeed_before_using_system_steps(self):
        with patch.object(Path, "exists", return_value=True), patch.object(subprocess, "run") as run:
            run.return_value.returncode = 0
            self.assertTrue(policy.system_allowed())
            run.return_value.returncode = 1
            self.assertFalse(policy.system_allowed())
            for error in (FileNotFoundError(), subprocess.TimeoutExpired("policy", 5)):
                run.side_effect = error
                self.assertFalse(policy.system_allowed())

    def test_approved_routes_match_registry_and_default_to_denial(self):
        registry = json.loads((APPMAN / "REGISTRY.json").read_text())
        self.assertEqual(policy.DATA_PACKAGES, set(registry) - {"calculator", "steam"})
        with patch.dict(os.environ, APPMAN_APPS_DIR="/data/artemis/applications"):
            for action in ("add", "update", "remove"):
                for key in ("steam", "future"):
                    with self.assertRaisesRegex(ValueError, "writable standard"):
                        policy.data_command(key, action)
                for key in policy.DATA_PACKAGES:
                    command = list(map(str, policy.data_command(key, action)))
                    self.assertIn(command[0], ("/bin/rm", "/bin/bash"))
                    if command[0] == "/bin/rm":
                        self.assertTrue(command[-1].startswith("/data/artemis/applications/"))
                    else:
                        self.assertTrue(Path(command[1]).is_file())
                    if key in policy.FLATPAKS:
                        self.assertIn(command[-1], registry[key]["check"])

    def test_flatpak_update_and_removal_never_touch_the_system(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            calls = root / "calls"
            (root / "apps/flatpak").mkdir(parents=True)
            for name in ("sudo", "flatpak"):
                script = root / name
                script.write_text(
                    '#!/bin/sh\necho "$0 $*" >> "$CALLS"\n'
                    'case "$1" in info) exit 1 ;; list) echo org.example.App ;; esac\n'
                )
                script.chmod(0o755)
            for action in ("update", "remove"):
                subprocess.run(
                    ["bash", APPMAN / "bin/flatpak-app.sh", action, "org.example.App"],
                    env={**os.environ, "PATH": f"{root}:{os.environ['PATH']}", "CALLS": str(calls),
                         "APPMAN_APPS_DIR": str(root / "apps"), "APPMAN_DATA_ONLY": "1"}, check=True,
                )
            log = calls.read_text()
            self.assertIn("install --user", log)
            self.assertIn("uninstall --user", log)
            self.assertNotIn("--system", log)
            self.assertNotIn("sudo", log)
