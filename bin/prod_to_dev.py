#!/usr/bin/env python3
"""Footswitch guided device conversion. --qr-preview is strictly read-only.

No third-party Python modules are needed. The normal entrypoint relocates itself
to /tmp before building the replacement, so exchanging the checkouts cannot
remove the running wizard. Do not run this as root: Git/SSH belong to the user.
"""
from __future__ import annotations

import argparse
import ctypes
import runpy
import stat
import base64
from collections import deque
import fcntl
import json
import os
from pathlib import Path
import re
import select
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import termios
import textwrap
import threading
import time
import tty

URL = "https://github.com/settings/keys"
REMOTE = "git@github.com:Trinity-Labs-Engineering/artemis-os-community.git"
TITLES = ("Git identity", "Register this device", "Review replacement",
          "Clone Dev", "Device bootstrap", "Verify Sources",
          "Build UI assets", "Reboot")
RESET = "\x1b[0m"
ACCENT = "\x1b[1;38;5;208m"
TEXT = "\x1b[38;5;255m"
MUTED = "\x1b[38;5;245m"
CYAN = "\x1b[38;5;81m"
GREEN = "\x1b[38;5;120m"
RED = "\x1b[1;38;5;203m"
QR_COLOR = "\x1b[30;107m"
ESCAPES = {b"\x1b[28~": "left", b"\x1b[31~": "right",
           b"\x1b[D": "left", b"\x1b[C": "right"}
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07]*(?:\x07|\x1b\\)")


def clean(value: str) -> str:
    return "".join(c for c in ANSI.sub("", value) if c.isprintable())


def qr(value: str) -> list[str]:
    if not shutil.which("qrencode"):
        return ["qrencode is required.", "Install: sudo apt-get install qrencode"]
    result = subprocess.run(["qrencode", "-t", "UTF8", "-m", "1", "-l", "L"],
                            input=value, text=True, capture_output=True, check=True)
    return result.stdout.splitlines()


def keypress(timeout: float = 0.2) -> str:
    if not select.select([sys.stdin], [], [], timeout)[0]:
        return ""
    data = os.read(sys.stdin.fileno(), 1)
    if not data:
        raise EOFError
    if data == b"\x03":
        raise KeyboardInterrupt
    if data == b"\x1b":
        while select.select([sys.stdin], [], [], 0.04)[0]:
            data += os.read(sys.stdin.fileno(), 1)
        return ESCAPES.get(data, "escape")
    # Read a whole UTF-8 character for names entered with a physical keyboard.
    count = 0 if data[0] < 128 else (1 if data[0] < 224 else 2 if data[0] < 240 else 3)
    for _ in range(count):
        data += os.read(sys.stdin.fileno(), 1)
    return data.decode("utf-8", errors="replace")


UNAVAILABLE = "Prod to Dev is unavailable on this image. Install the standard bundle with writable root on a separate development card."


def source_identity(*, opening=False):
    helper = Path("/usr/local/sbin/artemis-source-policy")
    try:
        info = helper.lstat()
        if (helper.resolve() != helper or not stat.S_ISREG(info.st_mode)
                or info.st_uid != 0 or info.st_mode & 0o022):
            raise PermissionError
        identity = (info.st_ino, info.st_mtime_ns, *runpy.run_path(str(helper))["check"]())
    except Exception as exc:
        raise RuntimeError(UNAVAILABLE) from exc
    if opening and shutil.disk_usage(Path.home()).free < 3 * 1024**3:
        raise RuntimeError("Prod to Dev needs 3 GiB free on root. Use a separate development card.")
    return identity


class Wizard:
    def __init__(self, preview: bool) -> None:
        self.preview = preview
        self.session = None if preview else source_identity(opening=True)
        self.home = Path.home()
        self.target = self.home / "artemis-os"
        self.state = Path("/data/artemis/settings/appman") / "prod-to-dev"
        self.identity = {"email": "", "name": ""}
        self.page = 1 if preview else 0
        self.show_codes = preview
        self.demo_key = False
        self.error = False
        self.public_key = ""
        self.ready = False
        self.started = False
        self.complete = False
        self.running = False
        self.failed = False
        self.message = ""
        self.tail: deque[str] = deque(maxlen=10)
        self.index = 0
        self.stage = 2
        self.process = None
        self.stop = threading.Event()
        self.commands: list[tuple[int, list[str], Path]] = []
        self.qrs: dict[str, list[str]] = {}
        self.last_frame = ""
        if preview:
            pub = self.home / ".ssh/id_ed25519.pub"
            if pub.exists():
                self.public_key = pub.read_text().strip()
                self.message = "READ-ONLY PREVIEW: existing public key. No setup or conversion actions are enabled."
            else:
                self.demo_key = True
                blob = b"\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20" + bytes(32)
                self.public_key = "ssh-ed25519 " + base64.b64encode(blob).decode() + " qr-preview@example.com"
                self.message = "READ-ONLY PREVIEW: demo QR only; do not register this demo key."
        else:
            try:
                saved = json.loads((self.state / "identity.json").read_text())
                if not isinstance(saved, dict):
                    raise ValueError("Identity must be a JSON object")
                for field in self.identity:
                    if isinstance(saved.get(field), str):
                        self.identity[field] = clean(saved[field])
            except FileNotFoundError:
                pass
            except (OSError, ValueError) as exc:
                self.message = f"Could not read saved identity; enter it again: {exc}"
            for field, setting in (("email", "user.email"), ("name", "user.name")):
                if not self.identity[field]:
                    result = subprocess.run(["git", "config", "--global", "--get", setting],
                                            text=True, capture_output=True)
                    self.identity[field] = clean(result.stdout.strip())

    def guard(self):
        if self.preview or source_identity() != self.session:
            raise RuntimeError(UNAVAILABLE)
        if hasattr(self, "stage_dir"):
            if (self.stage_dir.resolve() != self.stage_dir or
                    self.stage_dir.stat().st_ino != self.stage_inode):
                raise RuntimeError(UNAVAILABLE)

    def run_command(self, command: list[str], cwd: Path | None = None) -> str:
        """Short setup actions, before any checkout changes."""
        self.guard()
        result = subprocess.run(command, cwd=cwd or self.home, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if result.returncode:
            raise RuntimeError(f"{shlex.join(command)}: {clean(result.stdout)[-500:]}")
        return result.stdout.strip()

    def authorize(self) -> None:
        self.guard()
        result = subprocess.run(["sudo", "-n", "-v"], stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if result.returncode == 0:
            return
        # QR registration may take longer than sudo's cached authorization.
        # Let sudo own password entry with normal terminal settings, including
        # the native recovery terminal's on-screen keyboard.
        self.message = "Enter the device sudo password below (input is hidden)."
        self.render()
        sys.stdout.write("\r\n\x1b[?25h")
        sys.stdout.flush()
        termios.tcsetattr(sys.stdin, termios.TCSADRAIN, self.terminal_settings)
        try:
            result = subprocess.run(["sudo", "-v"])
        finally:
            tty.setcbreak(sys.stdin)
            sys.stdout.write("\x1b[?25l")
            self.last_frame = ""
        if result.returncode:
            raise RuntimeError("Sudo authorization failed. No conversion command was started.")

    def setup(self, *, graphical=False) -> None:
        self.guard()
        if not self.identity["email"] or "@" not in self.identity["email"] or not self.identity["name"]:
            raise RuntimeError("Enter your email and GitHub username / Git author name first.")
        if not graphical and not shutil.which("qrencode"):
            raise RuntimeError("Install qrencode with i first (uses sudo apt-get install -y qrencode).")
        self.guard()
        self.state.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.state.chmod(0o700)
        fd, temp = tempfile.mkstemp(prefix=".identity-", dir=self.state)
        try:
            with os.fdopen(fd, "w") as stream:
                json.dump(self.identity, stream)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temp, self.state / "identity.json")
        finally:
            if os.path.exists(temp):
                os.unlink(temp)
        self.run_command(["git", "config", "--global", "user.email", self.identity["email"]])
        self.run_command(["git", "config", "--global", "user.name", self.identity["name"]])
        ssh_dir = self.home / ".ssh"
        self.guard()
        ssh_dir.mkdir(mode=0o700, exist_ok=True)
        private = ssh_dir / "id_ed25519"
        public = ssh_dir / "id_ed25519.pub"
        if not private.exists():
            if public.exists():
                raise RuntimeError("Public key exists without its private key. Resolve ~/.ssh/id_ed25519 manually.")
            self.run_command(["ssh-keygen", "-t", "ed25519", "-C", self.identity["email"],
                              "-N", "", "-f", str(private)])
        elif not public.exists():
            value = self.run_command(["ssh-keygen", "-y", "-P", "", "-f", str(private)])
            self.guard()
            public.write_text(value + "\n")
        self.run_command(["ssh-keygen", "-l", "-f", str(public)])
        self.public_key = public.read_text().strip()
        self.ready = True
        self.message = "Existing SSH keys are kept. Scan the PUBLIC key only; the private key stays on this device."

    def edit(self, field: str) -> None:
        value = self.identity[field]
        while True:
            self.render(f"{field}: {value}_  [Enter saves; Escape cancels]")
            key = keypress()
            if key in ("\r", "\n"):
                self.identity[field] = value.strip()
                self.ready = False
                return
            if key == "escape":
                return
            if key in ("\x7f", "\b"):
                value = value[:-1]
            elif len(key) == 1 and key.isprintable() and len(value) < 200:
                value += key

    def plan(self) -> None:
        self.guard()
        if self.target.is_symlink() or self.target.resolve() != self.home.resolve() / "artemis-os":
            raise RuntimeError("Refusing to replace a symlinked or unexpected checkout path.")
        ssh = shlex.join(["ssh", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
                          "-o", "ConnectTimeout=15", "-o", "IdentitiesOnly=yes",
                          "-i", str(self.home / ".ssh/id_ed25519")])
        # Keep conversion on the registered key. Ignore inherited Git URL
        # rewrites without changing the player's saved Git identity or settings.
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_SSH_COMMAND=ssh, GIT_TERMINAL_PROMPT="0",
                        GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        ARTEMIS_GIT_TRANSPORT="ssh", ARTEMIS_SKIP_PIP_UPGRADE="1",
                        ARTEMIS_SKIP_SYSTEM_DEPS="1", ARTEMIS_SKIP_UI_BUILD="0")
        source_identity(opening=True)
        self.stage_dir = Path(tempfile.mkdtemp(dir=self.home, prefix=".artemis-stage-"))
        self.stage_inode = self.stage_dir.stat().st_ino
        def add(page: int, args: list[str], cwd: Path | None = None) -> None:
            self.commands.append((page, args, cwd or self.stage_dir))
        add(3, ["git", "clone", "--depth=1", "--filter=blob:none", "--branch", "dev", REMOTE, "." ])
        add(4, ["./scripts/device_bootstrap.sh", "--community"])
        add(5, ["git", "rev-parse", "--verify", "HEAD"])
        add(6, ["./src/houston/bin/build.sh"])
        add(6, ["./src/launchpad/bin/init.sh"])

    def prepare_environments(self):
        # Activation scripts and pip entry points record absolute paths.
        # Prepare them for their final location before exchanging the trees.
        for relative in ("src/artemis-fw/venv", "src/launchpad/.venv"):
            env = self.stage_dir / relative
            bindir = env / "bin"
            if (bindir.resolve() != bindir or not (bindir / "python").is_file()
                    or (bindir / "activate").is_symlink() or not (bindir / "activate").is_file()):
                raise RuntimeError(f"Missing or redirected environment: {relative}")
            for script in [env / "pyvenv.cfg", *bindir.iterdir()]:
                if script.is_symlink() or not script.is_file():
                    continue
                data = script.read_bytes()
                if b"\0" in data or os.fsencode(env) not in data:
                    continue
                self.guard()
                # Never overwrite an existing inode through a hard link.
                with tempfile.TemporaryDirectory(dir=env) as work:
                    copy = Path(work) / script.name
                    copy.write_bytes(data.replace(os.fsencode(env), os.fsencode(self.target / relative)))
                    copy.chmod(stat.S_IMODE(script.stat().st_mode))
                    os.replace(copy, script)

    def exchange(self):
        self.guard()
        if getattr(self, "switched", False):
            raise RuntimeError("Already switched. Verify both checkouts before reboot.")
        for name in ("main.sh", "src/launchpad/main.py", "src/launchpad/appman/bin/prod_to_dev.py",
                     "src/houston/ui/dist/index.html", "src/launchpad/ui/dist/index.html"):
            file = self.stage_dir / name
            if file.resolve() != file or not file.is_file() or not file.stat().st_size:
                raise RuntimeError(f"Replacement is missing {name}")
        update = self.stage_dir / "update.sh"
        if not update.exists():
            update.symlink_to("scripts/runners/update.sh")
        if not update.is_file() or update.resolve() != self.stage_dir / "scripts/runners/update.sh":
            raise RuntimeError("Missing or unexpected update script.")
        self.prepare_environments()
        libc = ctypes.CDLL(None, use_errno=True)
        fd = os.open(self.home, os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            self.guard()
            if libc.renameat2(fd, os.fsencode(self.stage_dir.name), fd,
                              os.fsencode(self.target.name), 2):  # RENAME_EXCHANGE
                raise OSError(ctypes.get_errno(), "Could not switch checkouts")
            self.switched = True
            self.session = (*self.session[:-1], self.stage_inode)
            self.stage_inode = self.stage_dir.stat().st_ino
            os.fsync(fd)
        finally:
            os.close(fd)

    def worker(self) -> None:
        try:
            self.guard()
            # Release emergency headroom automatically on failure or process death.
            with tempfile.TemporaryFile(dir=self.home) as reserve:
                self.guard()
                os.posix_fallocate(reserve.fileno(), 0, 512 * 1024**2)
                self.build()
        except (RuntimeError, OSError) as exc:
            self.failed = True
            self.message = str(exc)
            self.running = False

    def build(self) -> None:
        try:
            self.guard()
            with (self.state / "conversion.log").open("a", encoding="utf-8", buffering=1) as log:
                while self.index < len(self.commands) and not self.stop.is_set():
                    page, command, cwd = self.commands[self.index]
                    self.stage = self.page = page
                    heading = f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] {shlex.join(command)}"
                    self.tail.append(heading)
                    log.write(heading + "\n")
                    # All children keep the user's session/TTY for sudo's ticket.
                    self.guard()
                    if shutil.disk_usage(self.home).free < 128 * 1024**2:
                        raise RuntimeError("Insufficient root space. The active checkout is unchanged.")
                    process = subprocess.Popen(command, cwd=cwd, env=self.env,
                                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                               stderr=subprocess.STDOUT, text=True, errors="replace",
                                               process_group=0)
                    self.process = process
                    for line in process.stdout:
                        line = clean(line.rstrip())
                        self.tail.append(line)
                        log.write(line + "\n")
                    code = process.wait()
                    if code:
                        raise RuntimeError(f"Command exited {code}. Fix the cause, then press r to retry this command.")
                    self.process = None
                    self.index += 1
            if not self.stop.is_set():
                self.exchange()
                self.complete = True
                self.stage = self.page = 7
                self.message = f"Old checkout saved at {self.stage_dir}. Right reboots the device."
        except Exception as exc:
            self.failed = not getattr(self, "switched", False)
            self.message = str(exc)
        finally:
            # An output/logging error must not leave a build running while
            # the UI offers Retry. Stop its descendants before clearing busy.
            process = self.process
            if process is not None:
                if process.poll() is None:
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()
                    except ProcessLookupError:
                        pass
                if process.stdout is not None:
                    process.stdout.close()
                self.process = None
            self.running = False

    def start(self) -> None:
        self.guard()
        self.running = True
        self.failed = False
        self.message = "Running automatically. Stay in this terminal until both UI builds finish."
        self.thread = threading.Thread(target=self.worker, daemon=True)
        self.thread.start()

    def render(self, prompt: str = "") -> None:
        width, height = shutil.get_terminal_size((100, 40))
        width = max(1, width - 1)  # Leave the terminal's wrap column unused.

        def styled(value: str, color: str = TEXT) -> str:
            return color + clean(value)[:width] + RESET

        def paragraph(value: str, color: str = TEXT) -> list[str]:
            return [styled("  " + row, color) for row in textwrap.wrap(value, max(1, width - 4))]

        codes_screen = self.page == 1 and self.show_codes
        badge = "   PREVIEW / DEMO KEY" if self.demo_key else "   READ-ONLY PREVIEW" if self.preview else ""
        lines = [styled("  ARTEMIS / PROD TO DEV" + badge, ACCENT)]
        navigation = "  FS3 / Left  Back     FS5 / Right  Next     q  Exit"
        if codes_screen:
            # This screen contains only the two codes, their short captions,
            # and navigation. Keep the smaller GitHub code vertically centered
            # against the public-key code, with an uncolored gap between them.
            navigation = "  FS3 / Left  Instructions     FS5 / Right  " + ("Instructions" if self.preview else "Continue") + "     q  Exit"
            footer = [styled(navigation, CYAN)]
            if self.error or self.failed or prompt:
                footer = paragraph(prompt or self.message, RED if self.error or self.failed else CYAN)[:2] + footer
            elif self.demo_key:
                footer.insert(0, styled("  Demo key only - do not register it.", RED))
            for value in (URL, self.public_key):
                if value not in self.qrs:
                    self.qrs[value] = qr(value)
            left, right = self.qrs[URL], self.qrs[self.public_key]
            left_width = max(len(row) for row in left)
            right_width = max(len(row) for row in right)
            gap = 8
            panel_width = left_width + gap + right_width
            panel_height = max(len(left), len(right)) + 3
            available = max(0, height - 1 - len(lines) - len(footer))
            if panel_width > width or panel_height > available:
                lines += [""] + paragraph("Make the terminal larger or reduce text size to show both QR codes.", CYAN)
                lines += paragraph("Native terminal: top-right menu > Text -. SSH: enlarge the window.", MUTED)
            else:
                margin = " " * ((width - panel_width) // 2)
                lines += [""] * ((available - panel_height) // 2)
                code_height = panel_height - 3
                left_top = (code_height - len(left)) // 2 + 1
                right_top = (code_height - len(right)) // 2 + 1

                def cell(rows: list[str], size: int, top: int, row: int,
                         title: str, hint: str) -> str:
                    index = row - top
                    if 0 <= index < len(rows):
                        return QR_COLOR + rows[index].ljust(size) + RESET
                    if index == -1:
                        return CYAN + title[:size].center(size) + RESET
                    if index == len(rows):
                        return MUTED + hint[:size].center(size) + RESET
                    return " " * size

                for row in range(panel_height):
                    lines.append(margin + cell(left, left_width, left_top, row, "GITHUB", "New SSH key / Paste")
                                 + " " * gap
                                 + cell(right, right_width, right_top, row, "PUBLIC KEY", "Scan text / Copy"))
            lines += [""] * max(0, height - 1 - len(footer) - len(lines))
            visible = lines + footer
        else:
            lines += [styled("  " + ("Before you scan" if self.page == 1 else TITLES[self.page]), ACCENT),
                      styled("  " + "─" * max(0, min(width - 4, 66)), MUTED), ""]
            if self.page == 0:
                lines += paragraph("Set the Git identity used for this device. Saved details are filled in next time.", MUTED)
                lines += ["", styled("  EMAIL", CYAN), styled("  " + (self.identity['email'] or "Not set")),
                          styled("  e  Edit email", MUTED), "", styled("  GITHUB USERNAME / AUTHOR", CYAN),
                          styled("  " + (self.identity['name'] or "Not set")), styled("  n  Edit username / author", MUTED), ""]
                lines += paragraph("Continue to save your identity and generate or reuse this device's SSH key.")
                lines += paragraph("New keys have no passphrase. Existing keys stay in place.", MUTED)
                if not shutil.which("qrencode"):
                    lines += ["", styled("  i  Install qrencode", CYAN)]
            elif self.page == 1:
                lines += [styled("  COPY THE PUBLIC KEY", CYAN)]
                lines += paragraph("Scan the larger, right-hand QR as text. Use your phone scanner's Copy action.")
                lines += ["", styled("  ADD IT TO GITHUB", CYAN)]
                lines += paragraph("Scan the smaller, left-hand QR. Sign in, choose New SSH key, select Authentication, then paste the key and save.")
                lines += ["", styled("  RETURN TO THIS DEVICE", CYAN)]
                lines += paragraph("After saving the key on GitHub, press Right on the QR screen to continue.")
                lines += [""] + paragraph("Only the public key is shared. The private key stays on this device. Your scanner must support copying text.", MUTED)
                if self.demo_key:
                    lines += [""] + paragraph("This preview uses a demo key. Do not add it to GitHub.", RED)
                navigation = "  FS3 / Left  " + ("QR codes" if self.preview else "Identity") + "     FS5 / Right  Show QR codes     q  Exit"
            elif self.page == 2:
                lines += [styled("  REPLACE THE CHECKOUT", RED)]
                lines += paragraph(str(self.target))
                lines += [""] + paragraph("The original tree and local edits stay in a hidden sibling directory. Back up first.", RED)
                lines += [""] + paragraph("Continuing authorizes building dev alongside the current tree and switching after both UI builds succeed.")
                lines += [""] + paragraph("Close VSCodium first. Stay in this terminal until the builds finish. Reboot is a separate final action.", MUTED)
                navigation = "  FS3 / Left  QR codes     FS5 / Right  Replace and start     q  Exit"
            elif self.page == 7:
                lines += [styled("  READY FOR DEVELOPMENT", GREEN), ""]
                lines += paragraph("Both UI asset builds completed successfully.")
                lines += paragraph("Reboot to finish setting up the device.", MUTED)
                navigation = "  FS3 / Left  Build output     FS5 / Right  Reboot     q  Exit"
            else:
                count = max(1, len(self.commands))
                blocks = min(40, max(1, width - 6))
                done = blocks * self.index // count
                lines += ["  " + GREEN + "━" * done + MUTED + "━" * (blocks - done) + RESET,
                          styled(f"  Command {min(self.index + 1, count)} of {count}", CYAN), ""]
                lines += [styled("  " + row, MUTED) for row in list(self.tail)]
                lines += [""] + paragraph(f"Log: {self.state / 'conversion.log'}", MUTED)
            footer = []
            if self.message and (self.page != 1 or self.error or self.failed):
                footer += paragraph(self.message, RED if self.error or self.failed else GREEN if self.complete else MUTED)[:2]
            if prompt:
                footer += paragraph(prompt, CYAN)
            if self.failed:
                footer += [styled("  STOPPED  /  r  Retry the failed command", RED)]
            footer += ["", styled(navigation, CYAN)]
            visible = lines[:max(0, height - 1 - len(footer))] + footer
        # Clear in the terminal's default colors, including after white QR cells.
        frame = "\x1b[H" + (RESET + "\x1b[K\r\n").join(visible) + RESET + "\x1b[K\x1b[J"
        if frame != self.last_frame:
            sys.stdout.write(frame)
            sys.stdout.flush()
            self.last_frame = frame

    def loop(self) -> None:
        last_sudo = 0.0
        while True:
            if self.running and time.monotonic() - last_sudo > 30:
                self.guard()
                subprocess.run(["sudo", "-n", "-v"], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                last_sudo = time.monotonic()
            self.render()
            key = keypress()
            try:
                if key:
                    self.error = False
                if key == "q":
                    if self.running:
                        self.message = "Conversion is running. Let it finish before leaving this terminal."
                    else:
                        return
                elif self.preview:
                    if key in ("left", "right"):
                        self.show_codes = not self.show_codes
                elif key == "left":
                    if self.page == 1 and self.show_codes:
                        self.show_codes = False
                    else:
                        self.page = max(0, self.page - 1)
                        self.show_codes = self.page == 1
                elif key == "right":
                    if self.started:
                        if self.page == 7 and self.complete:
                            self.authorize()
                            self.run_command(["sudo", "-n", "reboot"])
                            return
                        if self.page == 1 and not self.show_codes:
                            self.show_codes = True
                        else:
                            self.page = min(self.stage, self.page + 1)
                    elif self.page == 0:
                        self.setup()
                        self.page = 1
                        self.show_codes = False
                    elif self.page == 1:
                        if not self.show_codes:
                            self.show_codes = True
                        else:
                            self.page = 2
                            self.message = "Review before continuing. Left returns to the QR codes."
                    elif self.page == 2:
                        self.authorize()
                        self.plan()
                        self.started = True
                        self.start()
                elif key in ("e", "n") and self.page == 0 and not self.started:
                    self.edit("email" if key == "e" else "name")
                elif key == "i" and self.page == 0 and not self.started:
                    # Package output is captured, so the page remains legible.
                    self.message = "Installing qrencode..."
                    self.render()
                    self.authorize()
                    self.run_command(["sudo", "-n", "apt-get", "install", "-y", "qrencode"])
                    self.qrs.clear()
                    self.message = "qrencode installed."
                elif key == "r" and self.failed and not self.running:
                    self.authorize()
                    self.start()
            except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
                self.error = True
                self.message = str(exc)


def graphical_loop(wizard):
    """One JSON request and response per line, over private inherited pipes."""
    last_refresh = 0
    for line in sys.stdin:
        request = json.loads(line)
        action = request.get("action")
        try:
            if action != "close":
                wizard.guard()
            if action == "setup" and not wizard.started:
                wizard.ready = False
                wizard.identity = {k: clean(str(request.get(k, "")))[:200].strip() for k in ("name", "email")}
                wizard.setup(graphical=True)
            elif action in ("replace", "retry", "reboot"):
                valid = ((action == "replace" and wizard.ready and not wizard.started)
                         or (action == "retry" and wizard.failed and not wizard.running)
                         or (action == "reboot" and wizard.complete))
                if not valid:
                    raise RuntimeError("This step is unavailable.")
                result = subprocess.run(["sudo", "-S", "-p", "", "-v"],
                                        input=request.get("password", "") + "\n", text=True,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if result.returncode:
                    raise RuntimeError("Sudo authorization failed. Check the device password.")
                if action == "reboot":
                    wizard.run_command(["sudo", "-n", "reboot"])
                else:
                    if action == "replace":
                        wizard.commands.clear()
                        wizard.plan()
                        wizard.started = True
                    wizard.start()
            elif action == "close" and not wizard.running:
                print('{"closed":true}', flush=True)
                return
            if wizard.running and time.monotonic() - last_refresh > 30:
                subprocess.run(["sudo", "-n", "-v"], stdin=subprocess.DEVNULL, capture_output=True)
                last_refresh = time.monotonic()
            state = dict(identity=wizard.identity, publicKey=wizard.public_key, target=str(wizard.target),
                         stage=TITLES[wizard.stage].title(), running=wizard.running, started=wizard.started,
                         failed=wizard.failed, complete=wizard.complete, message=wizard.message,
                         tail=list(wizard.tail), index=wizard.index, count=len(wizard.commands),
                         log=str(wizard.state / "conversion.log"))
        except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as error:
            state = {"error": str(error)}
        print(json.dumps(state), flush=True)
    if wizard.running:
        wizard.stop.set()
        wizard.thread.join()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qr-preview", action="store_true", help="Display QR codes only; never write settings, keys, or run conversion.")
    parser.add_argument("--staged", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--graphical", action="store_true")
    args = parser.parse_args()
    if not args.qr_preview:
        try:
            source_identity(opening=True)
        except RuntimeError as error:
            parser.error(str(error))
    if args.graphical and args.qr_preview:
        parser.error("--qr-preview requires the read-only terminal preview.")
    if not args.graphical and (not sys.stdin.isatty() or not sys.stdout.isatty()):
        parser.error("An interactive terminal is required.")
    if sys.version_info < (3, 11):
        parser.error("Python 3.11 or newer is required.")
    if not args.qr_preview and os.geteuid() == 0:
        parser.error("Run as the device user, without sudo.")
    # Copy the complete standalone program, not a wrapper referencing the checkout.
    if not args.qr_preview and not args.staged:
        directory = Path(tempfile.mkdtemp(prefix="artemis-prod-to-dev-"))
        staged = directory / "wizard.py"
        shutil.copyfile(__file__, staged)
        os.chdir(Path.home())
        os.execv(sys.executable, [sys.executable, str(staged), "--staged", *(["--graphical"] if args.graphical else [])])
    # Lock without creating a file, including in the read-only preview.
    # Linux permits flock on a directory opened read-only.
    lock = os.open(Path.home(), os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        parser.error("Another Prod To Dev wizard is already open.")
    wizard = Wizard(args.qr_preview)
    if args.graphical:
        graphical_loop(wizard)
        return
    original = termios.tcgetattr(sys.stdin)
    wizard.terminal_settings = original
    def terminate(_signum, _frame):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, terminate)
    signal.signal(signal.SIGHUP, terminate)
    try:
        tty.setcbreak(sys.stdin)
        sys.stdout.write("\x1b]0;Artemis Prod To Dev\x07\x1b[?1049h\x1b[?25l")
        wizard.loop()
    except (KeyboardInterrupt, EOFError):
        if wizard.running:
            wizard.stop.set()
            if wizard.process is not None:
                try:
                    os.killpg(wizard.process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            wizard.thread.join(timeout=5)
            print("\r\nConversion interrupted. See conversion.log before restarting.")
    finally:
        termios.tcsetattr(sys.stdin, termios.TCSADRAIN, original)
        sys.stdout.write("\x1b[0m\x1b[?25h\x1b[?1049l\x1b]0;Artemis Recovery Terminal\x07")
        sys.stdout.flush()
        os.close(lock)
    menu = os.getenv("ARTEMIS_PROD_TO_DEV_MENU", "")
    if menu and Path(menu).is_file() and not wizard.started:
        os.execv("/bin/bash", ["bash", menu])


if __name__ == "__main__":
    main()
