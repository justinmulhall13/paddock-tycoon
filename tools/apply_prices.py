#!/usr/bin/env python3
"""Pipe `luau tools/calibrate.luau` into this to write prices back into Config/Catalog.luau."""
import re, sys
path = "src/shared/Config/Catalog.luau"
src = open(path).read()
for line in sys.stdin:
    parts = line.split()
    if len(parts) != 2 or parts[0] == "#":
        continue
    key, val = parts[0], int(float(parts[1]))
    if key == "REBIRTH_CASH_BASE":
        src, n = re.subn(r"(Catalog\.REBIRTH_CASH_BASE = )[\d_]+", lambda m: m.group(1) + f"{val:_}", src)
    else:
        src, n = re.subn(r'(item\("%s", "[^"]*", "\w+", )[\d_]+' % re.escape(key), lambda m: m.group(1) + f"{val:_}", src)
    if n != 1:
        sys.exit(f"could not place {key}")
open(path, "w").write(src)
print("prices written")
