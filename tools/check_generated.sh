#!/bin/sh
# Fails when a generated Config table no longer matches its generator: Config/LapTimes
# (tools/gen_laptimes.luau) and Config/TyrePace (tools/gen_tyres.luau). Each generator is rebuilt
# from the working tree and handed the committed table's source to compare (the luau CLI cannot
# read files). Run from anywhere: sh tools/check_generated.sh   (about 5 s, one luau at a time)
set -e
cd "$(dirname "$0")/.."
mkdir -p build
python3 tools/lib/clibundle.py . tools/gen_laptimes.luau build/gen_laptimes.luau
luau build/gen_laptimes.luau -a "$(cat src/shared/Config/LapTimes.luau)" < /dev/null
python3 tools/lib/clibundle.py . tools/gen_tyres.luau build/gen_tyres.luau
luau build/gen_tyres.luau -a "$(cat src/shared/Config/TyrePace.luau)" < /dev/null
