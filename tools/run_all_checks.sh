#!/bin/sh
# Every offline check in one go (what CI runs, .github/workflows/checks.yml): selene, the compile
# check, the service tests, the generated tables, the two island gameplay tests that take a source
# (through tools/lib/argrun.py), then every tools/test_*.luau and tools/check_*.luau that runs on
# its own (the ones using REQ are bundled first with tools/lib/islandbundle.py). Needs luau,
# luau-compile, selene and python3 on PATH. About five minutes.
#   sh tools/run_all_checks.sh      (from anywhere)
# Each check runs with its output in a log file (no pipe, so its exit status is its own). A check
# fails on a non-zero exit status, or on "stacktrace:" in its output (an error some scripts print
# without failing). The run carries on after a failure, prints the failed checks' logs and exits 1.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build/checks
LOG=build/checks
failed=""
passed=0

run() {
	name=$1
	shift
	log="$LOG/$(echo "$name" | tr '/ ' '__').log"
	start=$(date +%s)
	"$@" < /dev/null > "$log" 2>&1
	status=$?
	if [ "$status" -eq 0 ] && grep -q 'stacktrace:' "$log"; then
		status=99
	fi
	took=$(($(date +%s) - start))
	if [ "$status" -eq 0 ]; then
		passed=$((passed + 1))
		echo "ok    $name (${took} s)"
	else
		failed="$failed $log"
		echo "FAIL  $name (exit status $status, ${took} s, log $log)"
	fi
}

bundled() {
	python3 tools/lib/islandbundle.py "$1" > /dev/null && luau "build/$(basename "$1")"
}

run "selene src" selene src
run check_compile sh tools/check_compile.sh
run test_services sh tools/test_services.sh
run check_generated sh tools/check_generated.sh
run test_roam python3 tools/lib/argrun.py tools/test_roam.luau @src/server/Services/VehicleService.luau \
	@src/server/Services/VehicleServiceParts/Body.luau @src/server/Services/VehicleServiceParts/Roam.luau
run test_island_build python3 tools/lib/argrun.py tools/test_island_build.luau @src/server/Island/IslandBuild.luau

for f in tools/test_*.luau tools/check_*.luau; do
	case $f in
	# run above, or by tools/test_services.sh with their sources
	*/test_roam.luau | */test_island_build.luau | */test_race_ai.luau | */test_race_launch.luau | \
		*/test_race_calm.luau | */test_feedback.luau) continue ;;
	esac
	if grep -q 'REQ(' "$f"; then
		run "$(basename "$f" .luau)" bundled "$f"
	else
		run "$(basename "$f" .luau)" luau "$f"
	fi
done

if [ -n "$failed" ]; then
	for log in $failed; do
		echo
		echo "===== $log (last 40 lines)"
		tail -40 "$log"
	done
	echo
	echo "run_all_checks: $passed passed, $(echo $failed | wc -w | tr -d ' ') FAILED"
	exit 1
fi
echo "run_all_checks: all $passed checks passed"
