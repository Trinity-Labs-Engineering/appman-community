from concurrent.futures import ThreadPoolExecutor
import contextlib
import errno
import importlib.util
import io
from pathlib import Path
import socket
import tempfile
import unittest
from unittest.mock import Mock, patch


spec = importlib.util.spec_from_file_location('vnc', Path(__file__).parents[1] / 'bin/vnc.py')
vnc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vnc)


class VncTests(unittest.TestCase):
    def test_skips_occupied_port(self):
        with socket.socket() as occupied:
            occupied.bind(('0.0.0.0', 0))
            first = occupied.getsockname()[1]
            selected = vnc.available_port(first, first + 10)
            self.assertGreater(selected, first)
            with socket.socket() as available:
                available.bind(('0.0.0.0', selected))

    def test_reports_exhausted_ports(self):
        with socket.socket() as occupied:
            occupied.bind(('0.0.0.0', 0))
            port = occupied.getsockname()[1]
            with self.assertRaisesRegex(RuntimeError, 'No free VNC port'):
                vnc.available_port(port, port)

    def test_does_not_hide_other_socket_errors(self):
        with patch.object(vnc.socket, 'socket') as socket_factory:
            socket_factory.return_value.__enter__.return_value.bind.side_effect = OSError(
                errno.EACCES, 'Permission denied')
            with self.assertRaises(PermissionError):
                vnc.available_port()

    def test_concurrent_starts_share_one_server_and_credentials(self):
        servers = []
        state = {'active': True, 'password': '0123-4567'}

        def start(runtime):
            config = Path(runtime) / 'artemis-vnc-test' / 'config'
            servers.append((42, config))
            return state, config

        with tempfile.TemporaryDirectory() as runtime, \
                patch.dict(vnc.os.environ, {'XDG_RUNTIME_DIR': runtime}), \
                patch.object(vnc, 'sessions', side_effect=lambda: list(servers)), \
                patch.object(vnc, 'start', side_effect=start) as launch, \
                patch.object(vnc, 'details', return_value=state), \
                ThreadPoolExecutor(4) as pool:
            self.assertEqual(list(pool.map(vnc.action, ['start'] * 4)), [state] * 4)
            self.assertEqual(vnc.action('status'), state)
            launch.assert_called_once_with(runtime)

    def test_launch_uses_and_displays_selected_port(self):
        process = Mock()
        process.poll.return_value = None
        output = io.StringIO()
        passwords = []
        servers = []

        def launch(args, **kwargs):
            config = Path(args[args.index('-C') + 1])
            self.assertIn('port=5901\n', config.read_text())
            password = next(line.split('=', 1)[1] for line in config.read_text().splitlines()
                            if line.startswith('password='))
            self.assertRegex(password, r'^[0-9]{4}-[0-9]{4}$')
            servers.append((42, config))
            passwords.append(password)
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            self.assertEqual(Path(args[args.index('-S') + 1]).parent, config.parent)
            self.assertIn('-Ldebug', args)
            return process

        with tempfile.TemporaryDirectory() as runtime, \
                patch.dict(vnc.os.environ, {'XDG_RUNTIME_DIR': runtime, 'WAYLAND_DISPLAY': 'wayland-0'}), \
                patch.object(vnc, 'sessions', side_effect=lambda: list(servers)), \
                patch.object(vnc.os, 'kill', side_effect=lambda pid, sig: servers.clear()) as stop, \
                patch.object(vnc.subprocess, 'check_output', return_value='192.0.2.1'), \
                patch.object(vnc, 'available_port', return_value=5901), \
                patch.object(vnc.subprocess, 'Popen', side_effect=launch), \
                patch.object(vnc.subprocess, 'run', return_value=Mock(stdout='192.0.2.1\n')), \
                patch.object(vnc.time, 'sleep'), \
                patch('builtins.input', side_effect=EOFError), \
                contextlib.redirect_stdout(output):
            # Closing the connection page must also stop a session that was
            # never accepted, including when an existing service owns 5900.
            with self.assertRaises(EOFError):
                vnc.main()
        self.assertIn('192.0.2.1::5901', output.getvalue())
        self.assertIn(f'Password: {passwords[0]}', output.getvalue())
        stop.assert_called_once_with(42, vnc.signal.SIGTERM)


if __name__ == '__main__':
    unittest.main()
