#!/usr/bin/env python3
"""Makes src/core/pad_ids.gd: which family each known controller belongs to.

The game names a controller's buttons as they are printed on it. Sony's, Microsoft's and
Nintendo's own controllers can be told by name, but the hundreds built by other makers
for the same consoles cannot. The controller library the engine uses, SDL, carries a
list of them by their USB numbers. This reads that list and writes the part the game
needs as a table of its own.

    python3 tools/pads/make_ids.py path/to/controller_list.h

The list is src/joystick/controller_list.h in SDL (https://github.com/libsdl-org/SDL),
(C) Valve Corporation, under the zlib licence. It is not kept in this repository:
download it, run this, and commit the table it writes. See CREDITS.md.
"""

import re
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parents[2] / "src" / "core" / "pad_ids.gd"

# The list's kinds of controller, and the family of button names each one takes here.
# Kinds that are not named (Steam's own controllers, 8BitDo's in their own mode) keep the
# plain names, as does anything the list does not hold.
FAMILIES = {
    "PS3Controller": "ps3",
    "PS4Controller": "ps4",
    "XInputPS4Controller": "ps4",
    "PS5Controller": "ps5",
    "PS5EdgeController": "ps5",
    "XBox360Controller": "xbox360",
    "XBoxOneController": "xbox",
    "XBoxEliteController": "xbox",
    "SwitchProController": "switch",
    "Switch2ProController": "switch",
    "SwitchInputOnlyController": "switch",
    "Switch2InputOnlyController": "switch",
    "SwitchJoyConLeft": "switch",
    "SwitchJoyConRight": "switch",
    "SwitchJoyConPair": "switch",
    "XInputSwitchController": "switch",
}

LINE = re.compile(
    r"^\s*\{\s*MAKE_CONTROLLER_ID\(\s*0x([0-9a-fA-F]{1,4})\s*,\s*0x([0-9a-fA-F]{1,4})\s*\)\s*,"
    r"\s*k_eControllerType_(\w+)\s*,"
)

HEAD = '''extends RefCounted
## Which family of button names a controller takes, by its USB numbers: the maker's id
## times 65536, plus the model's. It is how a pad built by another maker for a PlayStation
## or a Switch gets the names that are printed on it.
##
## Made by tools/pads/make_ids.py. Do not edit it by hand: run the tool again.
##
## The numbers come from the controller list in SDL (src/joystick/controller_list.h), which
## is (C) Valve Corporation and is offered under the zlib licence:
##
##   This software is provided 'as-is', without any express or implied warranty. In no
##   event will the authors be held liable for any damages arising from the use of this
##   software.
##
##   Permission is granted to anyone to use this software for any purpose, including
##   commercial applications, and to alter it and redistribute it freely, subject to the
##   following restrictions:
##
##   1. The origin of this software must not be misrepresented; you must not claim that
##      you wrote the original software. If you use this software in a product, an
##      acknowledgment in the product documentation would be appreciated but is not
##      required.
##   2. Altered source versions must be plainly marked as such, and must not be
##      misrepresented as being the original software.
##   3. This notice may not be removed or altered from any source distribution.
##
## This file is an altered form of that list: only the numbers and the kind of each
## controller are kept, and the kinds are gathered into the game's own six families.

const FAMILY: Dictionary = {
'''


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    table = {}
    skipped = {}
    for line in Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace").splitlines():
        found = LINE.match(line)
        if not found:
            continue
        vendor, product, kind = int(found.group(1), 16), int(found.group(2), 16), found.group(3)
        family = FAMILIES.get(kind)
        if family is None:
            skipped[kind] = skipped.get(kind, 0) + 1
            continue
        key = vendor << 16 | product
        # The list names a few controllers twice. The first mention is the one SDL goes by.
        table.setdefault(key, family)
    if len(table) < 400:
        print("only %d controllers read: is this SDL's controller_list.h?" % len(table))
        return 1
    lines = [HEAD]
    for key in sorted(table):
        lines.append('\t0x%08X: &"%s",\n' % (key, table[key]))
    lines.append("}\n")
    OUT.write_text("".join(lines), encoding="utf-8", newline="\n")
    count = {}
    for family in table.values():
        count[family] = count.get(family, 0) + 1
    print("wrote %s: %d controllers" % (OUT.relative_to(OUT.parents[2]), len(table)))
    print("  " + ", ".join("%s %d" % pair for pair in sorted(count.items())))
    print("  left with the plain names: " + ", ".join("%s %d" % pair for pair in sorted(skipped.items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
