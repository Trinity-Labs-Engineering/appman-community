#!/usr/bin/env python3
"""A centred seven-segment clock with persistent gradient colours."""
import argparse
import datetime
import json
import os
from pathlib import Path
import shutil
import tempfile


COLOURS = {
    'orange': (255, 85, 45),
    'yellow': (255, 210, 60),
    'lime': (191, 213, 125),
    'green': (60, 220, 110),
    'cyan': (60, 210, 230),
    'blue': (80, 130, 255),
    'purple': (175, 100, 255),
    'pink': (255, 100, 180),
    'red': (255, 65, 65),
    'white': (245, 245, 245),
}
DEFAULT_SCHEME = {'top': 'orange', 'bottom': 'lime'}


def load_scheme(path):
    scheme = DEFAULT_SCHEME.copy()
    try:
        saved = json.loads(path.read_text())
        if isinstance(saved, dict):
            for end in scheme:
                if isinstance(saved.get(end), str) and saved[end] in COLOURS:
                    scheme[end] = saved[end]
    except (OSError, ValueError):
        pass
    return scheme


def cycle_colour(path, end):
    scheme = load_scheme(path)
    colours = list(COLOURS)
    scheme[end] = colours[(colours.index(scheme[end]) + 1) % len(colours)]
    path.parent.mkdir(parents=True, exist_ok=True)
    # Atomic replacement protects the last saved preference on power loss.
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.clock-',
                                         delete=False) as output:
            temporary = Path(output.name)
            json.dump(scheme, output)
            output.write('\n')
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return scheme


def render(cols, rows, now, scheme):
    segments = ['abcdef', 'bc', 'abdeg', 'abcdg',
                'bcfg', 'acdfg', 'acdefg', 'abc', 'abcdefg', 'abcdfg']
    width = 9 if cols >= 76 else 7
    height = 9
    gap = 2
    canvas = []
    for y in range(height):
        line = ''
        for char in now:
            if char == ':':
                glyph = ('##' if y in (2, 6) else '  ')
            else:
                active = segments[int(char)]
                middle = height // 2
                if y in (0, middle, height - 1):
                    segment = {0: 'a', middle: 'g', height - 1: 'd'}[y]
                    glyph = ' ' + ('=' * (width - 2) if segment in active else ' ' * (width - 2)) + ' '
                else:
                    left, right = ('f', 'b') if y < middle else ('e', 'c')
                    glyph = ('|' if left in active else ' ') + ' ' * (width - 2) + ('|' if right in active else ' ')
            line += glyph + ' ' * gap
        canvas.append(line.rstrip())
    block_width = 6 * width + 4 + 7 * gap
    left = max(0, (cols - block_width) // 2)
    top = max(0, (rows - height) // 2)
    start, end = COLOURS[scheme['top']], COLOURS[scheme['bottom']]
    output = ['\033[H\033[2J']
    for y, line in enumerate(canvas):
        colour = ';'.join(str(round(a + (b - a) * y / (height - 1)))
                          for a, b in zip(start, end))
        output.append(f'\033[{top + y + 1};{left + 1}H\033[1;38;2;{colour}m{line}\033[0m')
    return ''.join(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cycle', choices=('top', 'bottom'))
    args = parser.parse_args()
    path = Path(os.environ.get('APPMAN_STATE_DIR', '/data/artemis/settings/appman')) / 'clock.json'
    scheme = load_scheme(path)
    if args.cycle:
        try:
            scheme = cycle_colour(path, args.cycle)
        except OSError as error:
            parser.exit(1, f'Could not save clock colours: {error}\n')
    cols, rows = shutil.get_terminal_size((80, 20))
    now = datetime.datetime.now().strftime('%H:%M:%S')
    print(render(cols, rows, now, scheme), end='', flush=True)


if __name__ == '__main__':
    main()
