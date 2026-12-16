import json
import os
from pathlib import Path
from shutil import copyfile
import subprocess
from tempfile import TemporaryDirectory
import unittest


APPMAN = Path(__file__).resolve().parents[1]


class RemovalTests(unittest.TestCase):
    def test_chiaki_appimage_install_launch_and_remove(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            apps = root / "applications"
            image = apps / "chiaki-ng" / "chiaki-ng.AppImage"
            commands = {
                "uname": "echo aarch64",
                "curl": (
                    'while [ "$1" != --output ]; do shift; done\n'
                    'cat > "$2" <<\'SCRIPT\'\n'
                    '#!/bin/sh\n'
                    'printf "launched %s\\n" "$1"\n'
                    'SCRIPT'
                ),
                "sha256sum": '[ "${VERIFY:-yes}" = yes ]',
                "flatpak": "exit 1",
            }
            for name, contents in commands.items():
                script = root / name
                script.write_text(f"#!/bin/sh\n{contents}\n")
                script.chmod(0o755)
            command = ["bash", str(APPMAN / "bin/chiaki-ng.sh")]
            env = {
                **os.environ, "APPMAN_APPS_DIR": str(apps),
                "PATH": f'{root}:{os.environ["PATH"]}', "WAYLAND_DISPLAY": "wayland-test",
            }
            subprocess.run([*command, "install"], env=env, check=True, capture_output=True)
            original = image.read_bytes()
            subprocess.run([*command, "status"], env=env, check=True)
            launched = subprocess.check_output([*command, "run", "--help"], env=env, text=True)
            self.assertEqual(launched, "launched --help\n")
            update = subprocess.run([*command, "install"], env={**env, "VERIFY": "no"}, capture_output=True)
            self.assertNotEqual(update.returncode, 0)
            self.assertEqual(image.read_bytes(), original)
            self.assertFalse(image.with_suffix(".AppImage.partial").exists())
            subprocess.run([*command, "remove"], env=env, check=True)
            self.assertFalse(image.exists())

    def test_flatpak_installs_and_runs_from_the_data_repository(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            apps = root / "applications"
            flatpak = root / "flatpak"
            flatpak.write_text(
                '#!/bin/sh\n'
                'printf "%s|%s\\n" "$FLATPAK_USER_DIR" "$*" >> "$CALLS"\n'
            )
            flatpak.chmod(0o755)
            calls = root / "calls"
            env = {
                **os.environ, "APPMAN_APPS_DIR": str(apps),
                "PATH": f'{root}:{os.environ["PATH"]}', "CALLS": str(calls), "WAYLAND_DISPLAY": "wayland-test",
            }
            command = ["bash", str(APPMAN / "bin/flatpak-app.sh")]
            app = "org.example.App"
            subprocess.run([*command, "install", app], env=env, check=True)
            subprocess.run([*command, "run", app], env=env, check=True)
            self.assertTrue(apps.is_dir())
            self.assertEqual(calls.read_text().splitlines(), [
                f"{apps}/flatpak|remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo",
                f"{apps}/flatpak|install --user -y --noninteractive flathub {app}",
                f"{apps}/flatpak|info --user {app}",
                f"{apps}/flatpak|run --user {app}",
            ])

    def test_application_storage_rejects_the_archive_and_user_files(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for variable in ("ARTEMIS_HOUSTON_ROOT", "ARTEMIS_USER_FILES_ROOT"):
                with self.subTest(variable=variable):
                    calls = root / "calls"
                    apps = root / "applications"
                    result = subprocess.run(
                        ["bash", str(APPMAN / "bin/flatpak-app.sh"), "install", "org.example.App"],
                        env={**os.environ, variable: str(root), "APPMAN_APPS_DIR": str(apps), "CALLS": str(calls)},
                        capture_output=True, text=True,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("must be outside", result.stderr)
                    self.assertFalse(apps.exists())

    def test_manifest_changes_only_after_verified_removal(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "appman.sh"
            copyfile(APPMAN / "appman.sh", script)
            (root / "bin").symlink_to(APPMAN / "bin", target_is_directory=True)
            registry = root / "REGISTRY.json"
            state = root / "state"
            state.mkdir()
            manifest = state / "manifest.json"
            manifest.write_text(json.dumps({"apps": ["demo"]}))
            installed = state / "installed"
            installed.touch()
            entry = {"title": "Demo", "check": 'test -e "$APPMAN_STATE_DIR/installed"'}
            command = ["bash", str(script), "remove", "demo", "--yes"]
            env = {**os.environ, "APPMAN_STATE_DIR": str(state)}

            for step in ("false", "true", 'rm -f "$APPMAN_STATE_DIR/installed"'):
                with self.subTest(step=step):
                    registry.write_text(json.dumps({"demo": {**entry, "remove": [step]}}))
                    result = subprocess.run(command, env=env, capture_output=True, text=True)
                    self.assertEqual(result.returncode == 0, not installed.exists(), result.stderr)
                    self.assertEqual(json.loads(manifest.read_text())["apps"], ["demo"] if installed.exists() else [])

    def test_retroarch_cleanup_selects_only_unused_retroarch_dependencies(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            apt = root / "apt-get"
            apt.write_text(
                '#!/bin/sh\n'
                'if [ "$1" = "-s" ]; then\n'
                '  printf "Remv retroarch-assets [1]\\nRemv unrelated [1]\\n"\n'
                'else\n'
                '  printf "%s\\n" "$*"\n'
                'fi\n'
            )
            query = root / "dpkg-query"
            query.write_text("#!/bin/sh\nexit 1\n")
            find = root / "find"
            find.write_text("#!/bin/sh\nexit 0\n")
            for command in (apt, query, find):
                command.chmod(0o755)

            result = subprocess.run(
                ["bash", str(APPMAN / "bin/remove-package.sh"), "apt",
                 "retroarch", "retroarch-assets", "libretro-core-info"],
                env={**os.environ, "PATH": f'{root}:{os.environ["PATH"]}'},
                capture_output=True, text=True, check=True,
            )
            self.assertEqual(result.stdout.splitlines(), ["remove -y retroarch-assets"])
