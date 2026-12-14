#!/usr/bin/env bash
# Run only against an explicitly selected x86_64 emulator. No physical target discovery.
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_HOME:?Point to an Android SDK with platform 36, build tools and the NDK}"
: "${JASPER_ENGINE:?Point to the engine directory containing platform/android/java-bridge}"
: "${ANDROID_SERIAL:?Select an isolated x86_64 emulator, e.g. emulator-5712}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || { echo "An emulator is required" >&2; exit 1; }
adb_runner() {
    "$ANDROID_HOME/platform-tools/adb" -P "${ANDROID_ADB_SERVER_PORT:-5037}" -s "$ANDROID_SERIAL" "$@"
}
test "$(adb_runner shell getprop ro.product.cpu.abi | tr -d '\r')" = x86_64
"${GRADLE:-gradle}" :app:assembleDebug "$@"
apk=app/build/outputs/apk/debug/app-debug.apk
# The manifest merger must have removed Internet access from this test package.
aapt=$(find "$ANDROID_HOME/build-tools" -type f -name aapt | sort -V | tail -1)
permissions=$("$aapt" dump permissions "$apk")
if grep -q 'android.permission.INTERNET' <<< "$permissions"; then
    echo "Expected offline test APK" >&2
    exit 1
fi
package=io.jasper.wortise.tests
adb_runner install -r "$apk"
adb_runner shell am force-stop "$package"
adb_runner shell am start -W -n "$package/io.jasper.wortise.BridgeTests" >/dev/null
pid=$(adb_runner shell pidof "$package" | tr -d '\r')
[[ "$pid" =~ ^[0-9]+$ ]]
for i in {1..45}; do
    result=$(adb_runner logcat -d --pid="$pid" -s WortiseRunner:I AndroidRuntime:E)
    if grep -Eq 'FAIL|FATAL EXCEPTION' <<< "$result"; then echo "$result" >&2; exit 1; fi
    if grep -q 'PASS Android bridge' <<< "$result"; then
        grep 'PASS Android bridge' <<< "$result"
        exit 0
    fi
    sleep 0.5
done
echo "No test result" >&2
exit 1
