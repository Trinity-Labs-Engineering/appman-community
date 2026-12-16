# Version Number

[Contributing](CONTRIBUTING.md) · [Software licence and exceptions](COPYING/COMMUNITY.md)
V0.1

## App navigation

Choose Utility, Music or Gaming to browse apps, and choose Back to return to
those groups. FS1 and FS2 move the selection; FS4 selects. FS3 toggles the
Downloaded Only list, and FS5 launches the selected app. The bottom row also
contains Downloaded Only, Remove All and Launch. Launch uses the last selected
app. Remove All asks for confirmation and removes installed AppMan apps.

Without footswitches, use 0–9 to choose the numbered entries and actions,
n/p to change pages, d for Downloaded Only, r for Remove All, and l to
launch the last selected app. Arrow keys and Enter also move and select.

Launchpad Packages and AppMan use `/data/artemis/applications` for new
Flatpak installs, the Chiaki-ng ARM64 AppImage, Mixing Station, btop, and Files. Houston backups and the USB
transfer drive have separate directories. Existing Debian Moonlight and
RetroArch installs are still supported. Writable standard cards can install host packages
through the system package manager.

On SD production, Files builds from the bundled nnn sources and btop and
VNC use binaries from the signed OS. Update refreshes those copies from
the current bundle. Flatpak uses a per-user repository on the data partition.
AppMan uses a writable home under the applications directory for these apps.
Steam requires system changes and is available only on writable standard cards.

Chiaki-ng installs or updates to the AppImage version pinned by this AppMan
release. An existing Chiaki-ng Flatpak remains launchable until the AppImage
is installed.

Files builds the bundled Artemis nnn checkout as `artemis-nnn`, also used by the
Artemis Files shortcut. Install/update Files to get the footswitch build and nano.
FS1/FS2 navigate, FS3 goes to the parent, FS4 enters a folder or accepts an action,
and FS5 cycles Open in nano, Select for move, Delete, Quit, and Back. Navigation
closes the action menu. Select for move, browse to the destination, then choose
Move here with FS5 and accept with FS4. Delete requires another FS4 to confirm;
FS5 cancels. Nano uses keyboard/onscreen keyboard input for editing and Ctrl+X to
exit. See [the full controls and tests](nnn/ARTEMIS.md).
Steam uses the third-party [Steam ARM installer](https://github.com/Scrumpper/Steam-ARM),
which downloads Valve's Steam client and configures dependencies. It requires an
ARM64 system and a graphical session; on older Armv8.0 CPUs it uses an emulated
x86 client. Hardware and game compatibility vary. Steam Link is not used.

## Calculator

Choose Utility → Calculator (mathstemis), or run `appman run calculator`.
Use **FS3** and **FS5** to browse the games, **FS4** to play, and **FS1**
to go back to AppMan. The keyboard equivalents are Left, Right, Enter, and Q.

In a game, **FS1** is Up, **FS2** is Down, **FS3** is Left, and **FS5** is
Right. **FS4** starts or resumes a game and performs its Space action during
play, such as flap, jump, fire, or reveal a minefield cell. Tap **TL** or press
Q to return to the selected game's slide. The terminal matches each FS label
to its LED colour. Keyboard controls still work, including F to flag in Mine.

Flappy, Snake, and Mine fit more cells into larger terminals at a fixed size.
Snake and Mine keep the current board when resized and fit the next round to
the new terminal size.

Each slide shows the three highest runs across difficulties. Dash ranks
distance by percentage, and Mines ranks winning times with the fastest first.
Existing personal bests fill the initial places. New rankings are saved in
`~/.appman/highscores`, or under `APPMAN_STATE_DIR/highscores` when set.

## Clock colours

On the clock screen, FS1 cycles the top gradient colour and FS2 cycles the
bottom colour. FS3, FS4 or FS5 returns to AppMan. Colour changes save
automatically to `/data/artemis/settings/appman/clock.json` and are restored
when the clock reopens. `APPMAN_STATE_DIR` overrides that storage directory.
The clock hides its text cursor and ignores ordinary typing. Escape also
returns to AppMan when using a physical keyboard.

## VNC screen sharing

`appman add vnc` installs WayVNC and OpenSSL. Choose Launch or run
`appman run vnc` to share the current Pi screen. Enter the exact `address::port`
shown on the connection page in TigerVNC, using the temporary credentials.
The password contains twelve random digits grouped as `xxxx-xxxx-xxxx`;
include the hyphens when typing it.
AppMan uses port 5900 when available, otherwise the first free port through
5999, so the Pi's existing VNC service can keep running. Each AppMan session
also uses its own WayVNC control socket.

Press Enter or FS4 to return while sharing; launch VNC again to stop the AppMan
session. Sharing ends on reboot.

## Moonlight PC settings

After pairing Moonlight with a PC, save its pairing settings to the persistent
data partition with:

```bash
./bin/backup_pc_settings.sh
```

After installing a new bundle and reinstalling Moonlight, restore them with:

```bash
./bin/backup_pc_settings.sh restore
```

The backup is stored outside this repository at
`/data/artemis/settings/appman/moonlight/<user>/Moonlight.conf` with owner-only
permissions. It contains Moonlight's private pairing key and must not be
committed or shared.

## Persistent Appman manifest

Every successful `appman add <app>` is recorded in
`/data/artemis/settings/appman/manifest.json`. After a bundle update, run:

```bash
appman restore
./bin/backup_pc_settings.sh restore
```

`appman manifest` shows the saved list. To create a manifest from applications
already installed before this feature, run `appman manifest sync`. Set
`APPMAN_STATE_DIR` to place the manifest and app settings on another persistent
location, such as an attached drive.

`appman remove <app>` is safe to use after an interrupted install. It runs the
app's removal steps even when the app is not registered as installed, clearing
that app's cached APT download or repairing the system Flatpak repository to
prune incomplete Flatpak downloads.

## Licence and acknowledgements

[Licence, credits and third-party terms](COPYING/README.md)
