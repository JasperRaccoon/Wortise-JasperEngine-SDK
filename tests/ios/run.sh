#!/usr/bin/env bash
# Supply the UUID of an isolated, booted simulator. Never targets a connected phone.
set -euo pipefail
cd "$(dirname "$0")"
: "${JASPER_ENGINE:?Point to the engine directory containing platform/apple/JasperNative.m}"
: "${SIMULATOR_UDID:?Select a booted iOS simulator}"
[[ "$SIMULATOR_UDID" =~ ^[A-Fa-f0-9-]+$ ]] || exit 1
python3 project.py
build_test() {
    xcodebuild -project build/WortiseTests.xcodeproj -scheme WortiseTests \
        -destination "$1" -derivedDataPath "$PWD/build/data" \
        -clonedSourcePackagesDirPath "$PWD/build/packages" -jobs "${JOBS:-4}" \
        CODE_SIGNING_ALLOWED=NO build > "$2" 2>&1 || { tail -30 "$2"; return 1; }
}
build_test 'generic/platform=iOS Simulator' build/simulator.log
package=io.jasper.wortise.tests
xcrun simctl install "$SIMULATOR_UDID" build/data/Build/Products/Debug-iphonesimulator/WortiseTests.app
data=$(xcrun simctl get_app_container "$SIMULATOR_UDID" "$package" data)
test -d "$data/Documents"
out="$data/Documents/result.txt"
rm -f "$out"
xcrun simctl launch --terminate-running-process "$SIMULATOR_UDID" "$package"
for i in {1..45}; do
    if test -f "$out"; then
        cat "$out"
        echo
        grep -q '^PASS iOS bridge' "$out"
        build_test 'generic/platform=iOS' build/device.log
        echo "PASS unsigned iOS build"
        python3 ../../tools/check_ios_privacy.py build/data/Build/Products/Debug-iphoneos/WortiseTests.app --require-att
        exit 0
    fi
    sleep 0.5
done
echo "No test result" >&2
exit 1
