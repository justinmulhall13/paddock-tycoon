#!/bin/sh
# Fails when a generated Config table no longer matches its generator: Config/LapTimes
# (tools/gen_laptimes.luau) and Config/TyrePace (tools/gen_tyres.luau). Each generator is rebuilt
# from the working tree and handed the committed table's source to compare (the luau CLI cannot
# read files; tools/lib/argrun.py inlines it). Run from anywhere: sh tools/check_generated.sh   (about 5 s, one luau at a time)
set -e
cd "$(dirname "$0")/.."
mkdir -p build
python3 tools/lib/clibundle.py . tools/gen_laptimes.luau build/gen_laptimes.luau
python3 tools/lib/argrun.py build/gen_laptimes.luau @src/shared/Config/LapTimes.luau
python3 tools/lib/clibundle.py . tools/gen_tyres.luau build/gen_tyres.luau
python3 tools/lib/argrun.py build/gen_tyres.luau @src/shared/Config/TyrePace.luau
