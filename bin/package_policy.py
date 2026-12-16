"""Approved package operations for a device without a writable system."""
from pathlib import Path
import os
import subprocess
import sys

POLICY = Path("/usr/local/sbin/artemis-source-policy")
STANDARD_ONLY = "This package needs a writable standard card."
FLATPAKS = {
    "pc": "com.moonlight_stream.Moonlight",
    "retroarch": "org.libretro.RetroArch",
    "musescore4": "org.musescore.MuseScore",
}
BINARIES = {"btop": "btop", "vnc": "wayvnc", "files": "artemis-nnn"}
DATA_PACKAGES = {*BINARIES, *FLATPAKS, "ps", "mixing-station"}


def system_allowed():
    # Keep standalone AppMan usable outside an Artemis image.
    if not Path("/etc/artemis").exists() and not POLICY.exists():
        return True
    try:
        return subprocess.run([str(POLICY)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=5, check=False).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def data_command(key, action):
    """No registry shell steps, sudo or system package fallback on a locked root."""
    if key not in DATA_PACKAGES or action not in ("add", "update", "remove"):
        raise ValueError(STANDARD_ONLY)
    helpers = Path(__file__).resolve().parent
    apps = Path(os.environ["APPMAN_APPS_DIR"])
    if key in FLATPAKS:
        operation = "install" if action == "add" else action
        return ["/bin/bash", helpers / "flatpak-app.sh", operation, FLATPAKS[key]]
    if key == "ps":
        operation = "remove" if action == "remove" else "install"
        return ["/bin/bash", helpers / "chiaki-ng.sh", operation]
    if key == "mixing-station":
        if action == "remove":
            return ["/bin/rm", "-f", "--", apps / key / "mixing-station-desktop.jar"]
        return ["/bin/bash", helpers / "install-mixing-station.sh"]
    binary = BINARIES[key]
    if action == "remove":
        return ["/bin/rm", "-f", "--", apps / "bin" / binary]
    if key == "files":
        return ["/bin/bash", helpers / "install_nnn.sh"]
    return ["/bin/bash", helpers / "install-cached.sh", binary]


if __name__ == "__main__":
    if sys.argv[1:] == ["--system"]:
        sys.exit(0 if system_allowed() else 1)
    try:
        command = data_command(*sys.argv[1:])
    except ValueError as error:
        sys.exit(str(error))
    os.environ["APPMAN_DATA_ONLY"] = "1"
    os.execv(command[0], command)
