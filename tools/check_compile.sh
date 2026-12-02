#!/bin/sh
# Compiles every source file with luau-compile. selene and the luau CLI tests do not catch
# compiler limits such as "Out of local registers" (200 per function, including a module's
# top-level locals), which only show up when Studio loads the module.
cd "$(dirname "$0")/.." || exit 1
fail=0
for f in $(find src -name '*.luau'); do
	out=$(luau-compile --null "$f" 2>&1) || { echo "$out" | head -1; fail=1; }
done
if [ "$fail" -eq 0 ]; then echo "check_compile: every source file compiles"; fi
exit $fail
