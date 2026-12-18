#!/usr/bin/env python3
"""Run a luau CLI test with whole source files as its arguments, without putting them on the
command line. `luau test.luau -a "$(cat file)"` fails on Linux with "Argument list too long" once
one argument passes 128 KB (MAX_ARG_STRLEN); macOS has no such per-argument limit. This writes
build/argrun/<test name>.luau: the test's own source wrapped in a function that receives the
arguments as string literals (`...` in the test is unchanged), with its relative requires
("./x", "../lib/y") pointed back at the test's folder, then runs it with the plain luau CLI and
exits with its status. Line numbers in errors are the test's own (the wrapper adds nothing before
line 1), only the chunk name is the build/argrun copy.

usage (repo root): python3 tools/lib/argrun.py <test.luau> [arg ...]
  an argument "@path" is replaced by that file's text; anything else is passed as it is
  stdin is /dev/null (the luau CLI starts a REPL on a terminal otherwise)"""
import os, re, subprocess, sys

if len(sys.argv) < 2:
    sys.exit(__doc__)
here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.dirname(os.path.dirname(here))
test = os.path.abspath(sys.argv[1])
outdir = os.path.join(repo, "build", "argrun")
os.makedirs(outdir, exist_ok=True)
out = os.path.join(outdir, os.path.basename(test))
testdir = os.path.dirname(test)


def literal(text):
    level = 0
    while ("]" + "=" * level + "]") in text:
        level += 1
    eq = "=" * level
    # a newline right after the opening bracket is dropped by Luau, so add one
    return "[" + eq + "[\n" + text + "]" + eq + "]"


def rerequire(m):
    target = os.path.normpath(os.path.join(testdir, m.group(2)))
    rel = os.path.relpath(target, outdir)
    if not rel.startswith("."):
        rel = "./" + rel
    return 'require(%s%s%s)' % (m.group(1), rel, m.group(1))


args = []
for a in sys.argv[2:]:
    if a.startswith("@"):
        with open(a[1:], encoding="utf-8") as f:
            args.append(f.read())
    else:
        args.append(a)

with open(test, encoding="utf-8") as f:
    src = f.read()
src = re.sub(r'require\((["\'])(\.\.?/[^"\']+)\1\)', rerequire, src)
src = re.sub(r'^export type', 'type', src, flags=re.M)

with open(out, "w", encoding="utf-8") as f:
    f.write("local function __argrun_main(...) " + src)
    f.write("\nend\nreturn __argrun_main(\n")
    f.write(",\n".join(literal(a) for a in args))
    f.write("\n)\n")

with open(os.devnull) as null:
    sys.exit(subprocess.call(["luau", out], stdin=null))
