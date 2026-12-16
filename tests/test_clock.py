import importlib.util
import os
from pathlib import Path
import pty
import re
import select
import subprocess
import tempfile
import termios
import unittest


APPMAN = Path(__file__).parents[1]
spec = importlib.util.spec_from_file_location('clock', APPMAN / 'bin/clock.py')
clock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(clock)


class ClockTests(unittest.TestCase):
    def test_colours_save_independently_and_wrap(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'settings/clock.json'
            original = clock.load_scheme(path)
            top_changed = clock.cycle_colour(path, 'top')
            self.assertNotEqual(top_changed['top'], original['top'])
            self.assertEqual(top_changed['bottom'], original['bottom'])
            both_changed = clock.cycle_colour(path, 'bottom')
            self.assertEqual(both_changed['top'], top_changed['top'])
            self.assertNotEqual(both_changed['bottom'], original['bottom'])
            # Reopen in a fresh Python process using the persistent directory.
            result = subprocess.run(
                ['python3', str(APPMAN / 'bin/clock.py')],
                env={**os.environ, 'APPMAN_STATE_DIR': str(path.parent)},
                capture_output=True, text=True, check=True)
            colour = ';'.join(map(str, clock.COLOURS[both_changed['top']]))
            self.assertIn(f'38;2;{colour}m', result.stdout)
            for _ in range(len(clock.COLOURS) - 1):
                clock.cycle_colour(path, 'top')
                clock.cycle_colour(path, 'bottom')
            self.assertEqual(clock.load_scheme(path), original)

    def test_invalid_settings_fall_back_to_defaults(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'clock.json'
            for saved in ('broken json', '[]', '{"top": [], "bottom": "unknown"}'):
                path.write_text(saved)
                self.assertEqual(clock.load_scheme(path), clock.DEFAULT_SCHEME)

    def test_clock_is_centred_without_instruction_row(self):
        for rows in (19, 20, 24, 40):
            with self.subTest(rows=rows):
                output = clock.render(100, rows, '12:34:56', clock.DEFAULT_SCHEME)
                positions = re.findall(r'\x1b\[(\d+);(\d+)H', output)
                self.assertEqual(len(positions), 9)
                top, bottom = int(positions[0][0]), int(positions[-1][0])
                self.assertLessEqual(abs((top - 1) - (rows - bottom)), 1)
                self.assertNotIn('Press', output)
                self.assertIn('38;2;255;85;45m', output)
                self.assertIn('38;2;191;213;125m', output)

    def test_footswitches_cycle_then_bottom_switches_exit(self):
        source = (APPMAN / 'appman.sh').read_text().rsplit('main "$@"', 1)[0]
        # Run the real shell input decoder and clock loop; record renderer calls.
        script = source + '\npython3() { printf "render %s\\n" "$*"; }\nclock_tui\n'
        with tempfile.NamedTemporaryFile(mode='w', suffix='.sh') as shell:
            shell.write(script)
            shell.flush()
            for bottom in ('28', '29', '31'):
                with self.subTest(bottom=bottom):
                    result = subprocess.run(
                        ['bash', shell.name],
                        input=f'\x1b[25~\x1b[26~\x1b[{bottom}~',
                        text=True, capture_output=True, timeout=5)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertTrue(result.stdout.startswith('\x1b[?25l'))
                    self.assertTrue(result.stdout.endswith('\x1b[?25h'))
                    calls = re.sub(r'\x1b\[\?25[lh]', '', result.stdout).splitlines()
                    self.assertEqual(len(calls), 3)
                    self.assertNotIn('--cycle', calls[0])
                    self.assertIn('--cycle top', calls[1])
                    self.assertIn('--cycle bottom', calls[2])

    def test_typing_does_not_exit_or_change_colours(self):
        source = (APPMAN / 'appman.sh').read_text().rsplit('main "$@"', 1)[0]
        script = source + '\npython3() { printf "render %s\\n" "$*"; }\nclock_tui\n'
        with tempfile.NamedTemporaryFile(mode='w', suffix='.sh') as shell:
            shell.write(script)
            shell.flush()
            result = subprocess.run(['bash', shell.name], input='hello123\r\x1b[29~',
                                    text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.count('render '), 10)
        self.assertNotIn('--cycle', result.stdout)
        self.assertTrue(result.stdout.endswith('\x1b[?25h'))

    def test_clock_disables_echo_during_render_and_restores_terminal(self):
        source = (APPMAN / 'appman.sh').read_text().rsplit('main "$@"', 1)[0]
        script = source + '\npython3() { printf "frame\\n"; sleep 0.2; }\nclock_tui\n'
        master, slave = pty.openpty()
        process = None
        try:
            original = termios.tcgetattr(slave)
            with tempfile.NamedTemporaryFile(mode='w', suffix='.sh') as shell:
                shell.write(script)
                shell.flush()
                process = subprocess.Popen(['bash', shell.name], stdin=slave, stdout=slave, stderr=slave)
                output = b''
                while b'frame' not in output:
                    self.assertTrue(select.select([master], [], [], 5)[0], 'clock did not render')
                    output += os.read(master, 4096)
                self.assertFalse(termios.tcgetattr(slave)[3] & termios.ECHO)
                # Type during the renderer's sleep, outside read -s's window.
                os.write(master, b'abc\x1b[29~')
                self.assertEqual(process.wait(timeout=5), 0)
                self.assertEqual(termios.tcgetattr(slave), original)
                self.assertTrue(select.select([master], [], [], 1)[0])
                output += os.read(master, 4096)
                self.assertNotIn(b'abc', output)
                self.assertIn(b'\x1b[?25h', output)
        finally:
            if process is not None and process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
            os.close(slave)


if __name__ == '__main__':
    unittest.main()
