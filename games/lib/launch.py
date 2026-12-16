"""Expose the OS power-button notification to the active calculator game."""

import os
import socket
import sys


# The OS sends short presses here. Houston owns the address while it runs.
HOME_BUTTON_ADDRESS = "\0artemis-houston-home"


def main():
    env = os.environ.copy()
    env.pop("APPMAN_GAME_HOME_FD", None)
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as button:
        try:
            button.bind(HOME_BUTTON_ADDRESS)
        except OSError:
            # Keyboard and footswitch controls still work if Houston owns it.
            pass
        else:
            button.set_inheritable(True)
            env["APPMAN_GAME_HOME_FD"] = str(button.fileno())
        os.execvpe("bash", ["bash", *sys.argv[1:]], env)


if __name__ == "__main__":
    main()
