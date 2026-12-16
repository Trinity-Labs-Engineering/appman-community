#!/usr/bin/env python3
"""Share the existing compositor output for one explicitly started session."""
import fcntl
import json
import glob
import errno
import os
from pathlib import Path
import secrets
import shutil
import sys
import textwrap
import signal
import socket
import subprocess
import tempfile
import termios
import tty
import select
import time


def show_screen(lines):
    """Draw a full-width AppMan-style frame, wrapping text to fit."""
    width = max(4, shutil.get_terminal_size((80, 20)).columns)
    inner = width - 2
    unicode_border = 'UTF' in (sys.stdout.encoding or '').upper()
    tl, tr, bl, br, hz, vt = ('╔', '╗', '╚', '╝', '═', '║') if unicode_border else ('+', '+', '+', '+', '-', '|')
    border = '\033[0;36m' if sys.stdout.isatty() else ''
    reset = '\033[0m' if border else ''
    print('\033[H\033[2J' if sys.stdout.isatty() else '', end='')
    print(f'{border}{tl}{hz * inner}{tr}{reset}')
    for line in lines:
        for part in textwrap.wrap(line, width=max(1, inner - 2), replace_whitespace=False) or ['']:
            print(f'{border}{vt}{reset} {part:<{inner - 2}} {border}{vt}{reset}')
    print(f'{border}{bl}{hz * inner}{br}{reset}')


def wait_for_confirm():
    """Accept Enter or the FS4 escape sequence without leaving tty settings changed."""
    if not sys.stdin.isatty():
        input()
        return
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    try:
        tty.setcbreak(fd)
        while True:
            char = os.read(fd, 1)
            if not char or char in (b'\r', b'\n'):
                return
            if char == b'\x1b':
                sequence = b''
                while len(sequence) < 4 and select.select([fd], [], [], 0.3)[0]:
                    sequence += os.read(fd, 1)
                    if sequence.endswith(b'~'):
                        break
                if sequence == b'[29~':
                    return
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)


def available_port(first=5900, last=5999):
    """Keep the system VNC service intact when it already owns port 5900."""
    for port in range(first, last + 1):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            try:
                listener.bind(('0.0.0.0', port))
            except OSError as error:
                if error.errno == errno.EADDRINUSE:
                    continue
                raise
            return port
    raise RuntimeError(f'No free VNC port in {first}-{last}. Stop an unused VNC session and try again.')


def sessions():
    """Find AppMan servers even before a legacy terminal writes its PID file."""
    for proc in Path('/proc').glob('[0-9]*'):
        try:
            if proc.stat().st_uid != os.getuid() or (proc/'comm').read_text().strip() != 'wayvnc':
                continue
            args = (proc/'cmdline').read_bytes().decode().split('\0')
            if '-C' in args:
                config = Path(args[args.index('-C') + 1])
                if config.name == 'config' and config.parent.name.startswith('artemis-vnc-'):
                    yield int(proc.name), config
        except (OSError, UnicodeError, IndexError):
            continue


def details(config):
    state = {'active': True}
    if config.exists():
        values = dict(line.split('=', 1) for line in config.read_text().splitlines() if '=' in line)
        ips = subprocess.check_output(['hostname', '-I'], text=True).split()
        state.update(username=values['username'], password=values['password'],
                     addresses=[f"{ip}::{values['port']}" for ip in ips if ':' not in ip]
                               or [f"{socket.gethostname()}.local::{values['port']}"])
    else:
        state['message'] = 'This older session no longer has a saved password. Stop and start sharing for new credentials.'
    return state


def action(request, *, only_config=None):
    runtime = os.environ.get('XDG_RUNTIME_DIR', f'/run/user/{os.getuid()}')
    with (Path(runtime)/'artemis-vnc.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        current = list(sessions())
        if request == 'stop' or (request == 'toggle' and current):
            for pid, config in current:
                if only_config is not None and config != only_config:
                    continue
                os.kill(pid, signal.SIGTERM)
                for _ in range(50):
                    if (pid, config) not in sessions():
                        break
                    time.sleep(.1)
                else:
                    raise RuntimeError('VNC is still stopping.')
                if config.parent.parent == Path(runtime):
                    shutil.rmtree(config.parent, ignore_errors=True)
            return {'active': False}
        if current:
            return details(current[0][1])
        if request == 'status':
            return {'active': False}
        state, config = start(runtime)
        if request == 'toggle':
            state['config'] = config
        return state


def start(runtime):
    env = dict(os.environ, XDG_RUNTIME_DIR=runtime)
    if not env.get('WAYLAND_DISPLAY'):
        sockets = [p for p in sorted(glob.glob(runtime + '/wayland-*')) if Path(p).is_socket()]
        if not sockets:
            raise RuntimeError('No running Wayland desktop found. Start Launchpad first.')
        env['WAYLAND_DISPLAY'] = sockets[0]
    port = available_port()
    root = Path(tempfile.mkdtemp(prefix='artemis-vnc-', dir=runtime))
    try:
        password = '-'.join(f'{secrets.randbelow(10000):04d}' for _ in range(2))
        subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
                        '-keyout', str(root/'key.pem'), '-out', str(root/'cert.pem'),
                        '-days', '1', '-subj', '/CN=Artemis'], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        config = root/'config'
        config.write_text(f'address=0.0.0.0\nport={port}\nenable_auth=true\nusername=artemis\npassword={password}\nprivate_key_file={root}/key.pem\ncertificate_file={root}/cert.pem\n')
        config.chmod(0o600)
        with (root/'log').open('w+') as log:
            local = Path(os.environ.get("APPMAN_APPS_DIR", "/data/artemis/applications")) / "bin/wayvnc"
            executable = str(local) if os.access(local, os.X_OK) else "wayvnc"
            process = subprocess.Popen([executable, '-Ldebug', '-S', str(root/'control.sock'),
                                        '-C', str(config)], env=env, stdout=log, stderr=log, start_new_session=True)
            keep_running = False
            try:
                time.sleep(1)
                if process.poll() is not None:
                    log.seek(0)
                    raise RuntimeError('VNC could not start: ' + log.read()[-1500:])
                state = details(config)
                keep_running = True
                return state, config
            finally:
                if not keep_running and process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()

    except BaseException:
        shutil.rmtree(root, ignore_errors=True)
        raise


def main():
    state = action('toggle')
    lines = ['ARTEMIS SCREEN SHARING', '']
    if state['active']:
        lines += ['In TigerVNC, enter:', *state['addresses'], 'Username: ' + state['username'],
                  'Password: ' + state['password'], 'Accept the temporary Artemis certificate.',
                  'Launch VNC again to stop sharing.']
    else:
        lines.append('Screen sharing stopped.')
    try:
        show_screen(lines + ['', 'Press Enter or FS4 to return to AppMan.'])
        wait_for_confirm()
    except BaseException:
        if state.get('config'):
            action('stop', only_config=state['config'])
        raise


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(error)
        raise SystemExit(1)
