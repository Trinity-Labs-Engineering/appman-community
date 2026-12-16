import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'bin'))
import prod_to_dev as wizard


class Conversion(unittest.TestCase):
    def test_denial_precedes_setup_and_staging(self):
        for args in ([], ['--graphical'], ['--staged'], ['--staged', '--graphical']):
            with (self.subTest(args=args), patch.object(sys, 'argv', ['wizard', *args]),
                  patch.object(wizard, 'source_identity', side_effect=RuntimeError('refused')),
                  patch.object(tempfile, 'mkdtemp') as stage, patch.object(wizard.subprocess, 'run') as command,
                  patch.object(wizard.subprocess, 'Popen') as launch, self.assertRaises(SystemExit)):
                try:
                    wizard.main()
                finally:
                    stage.assert_not_called()
                    launch.assert_not_called()
                    command.assert_not_called()

    def fixture(self):
        root = self.enterContext(tempfile.TemporaryDirectory())
        w = object.__new__(wizard.Wizard)
        w.home = Path(root)
        w.preview = False
        w.target = w.home / 'artemis-os'
        w.target.mkdir()
        (w.target / 'sentinel').write_text('working')
        w.session = (w.target.stat().st_ino,)
        self.policy = self.enterContext(patch.object(wizard, 'source_identity', return_value=w.session))
        w.commands = []
        w.plan()
        self.assertNotIn('rm', [word for _, command, _ in w.commands for word in command])
        return w

    def test_conversion_uses_community_dev_and_device_ssh_for_nested_sources(self):
        with patch.dict(os.environ, {'ARTEMIS_GIT_TRANSPORT': 'https',
                                     'GIT_CONFIG_COUNT': '1', 'GIT_CONFIG_PARAMETERS': 'inherited'}):
            w = self.fixture()
        _, clone, cwd = w.commands[0]
        self.assertEqual(cwd, w.stage_dir)
        self.assertEqual(clone[clone.index('--branch') + 1], 'dev')
        self.assertEqual(clone[-2:], ['git@github.com:Trinity-Labs-Engineering/artemis-os-community.git', '.'])
        self.assertEqual(w.commands[1][1], ['./scripts/device_bootstrap.sh', '--community'])
        self.assertEqual(w.env['ARTEMIS_GIT_TRANSPORT'], 'ssh')
        self.assertIn(str(w.home / '.ssh/id_ed25519'), w.env['GIT_SSH_COMMAND'])
        self.assertEqual(w.env['GIT_CONFIG_GLOBAL'], os.devnull)
        self.assertEqual(w.env['GIT_CONFIG_NOSYSTEM'], '1')
        self.assertNotIn('GIT_CONFIG_COUNT', w.env)
        self.assertNotIn('GIT_CONFIG_PARAMETERS', w.env)

    def test_stale_session_and_missing_build_preserve_checkout(self):
        w = self.fixture()
        with self.assertRaises(RuntimeError):
            w.exchange()
        self.policy.return_value = (0,)
        with patch.object(wizard.subprocess, 'run') as command:
            for action in (w.exchange, w.start, w.authorize, w.setup):
                with self.assertRaises(RuntimeError):
                    action()
            command.assert_not_called()
        self.assertEqual((w.target / 'sentinel').read_text(), 'working')

    def test_atomic_exchange_preserves_original(self):
        w = self.fixture()
        for name in ('main.sh','src/launchpad/main.py','src/launchpad/appman/bin/prod_to_dev.py',
                     'src/houston/ui/dist/index.html','src/launchpad/ui/dist/index.html','scripts/runners/update.sh'):
            file = w.stage_dir / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text('replacement')
        for name in ('src/artemis-fw/venv', 'src/launchpad/.venv'):
            env = w.stage_dir / name
            (env / 'bin').mkdir(parents=True)
            (env / 'bin/python').symlink_to(sys.executable)
            (env / 'bin/activate').write_text(f'VIRTUAL_ENV="{env}"')
            (env / 'bin/pip').write_text(f'#!{env}/bin/python')
            (env / 'bin/pip').chmod(0o755)
        with patch.object(wizard.ctypes, 'CDLL') as libc:
            libc.return_value.renameat2.return_value = -1
            with self.assertRaises(OSError):
                w.exchange()
            self.assertEqual((w.target / 'sentinel').read_text(), 'working')
        w.exchange()
        self.assertEqual((w.stage_dir / 'sentinel').read_text(), 'working')
        self.assertEqual((w.target / 'main.sh').read_text(), 'replacement')

        for name in ('src/artemis-fw/venv', 'src/launchpad/.venv'):
            env = w.target / name
            self.assertEqual((env / 'bin/activate').read_text(), f'VIRTUAL_ENV="{env}"')
            self.assertEqual((env / 'bin/pip').read_text(), f'#!{env}/bin/python')
            self.assertTrue(os.access(env / 'bin/pip', os.X_OK))
            self.assertTrue((env / 'bin/python').is_symlink())

    def test_redirected_environment_denied(self):
        w = self.fixture()
        env = w.stage_dir / 'src/artemis-fw/venv'
        env.parent.mkdir(parents=True)
        env.symlink_to(w.target)
        with self.assertRaises(RuntimeError):
            w.prepare_environments()
        self.assertEqual((w.target / 'sentinel').read_text(), 'working')
