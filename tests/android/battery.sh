#!/usr/bin/env bash
# DT Exchange battery crash on a rooted x86_64 emulator (google_apis image), with and without the guard.
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_HOME:?Point to an Android SDK with platform 36, build tools and the NDK}"
: "${JASPER_ENGINE:?Point to the engine directory containing platform/android/java-bridge}"
: "${ANDROID_SERIAL:?Select an isolated x86_64 emulator, e.g. emulator-5712}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]] || { echo "An emulator is required" >&2; exit 1; }
adb_runner() {
    "$ANDROID_HOME/platform-tools/adb" -P "${ANDROID_ADB_SERVER_PORT:-5037}" -s "$ANDROID_SERIAL" "$@"
}
package=io.jasper.wortise.tests
wait_for() {
    for _ in {1..40}; do
        result=$(adb_runner logcat -d --pid="$pid" -s WortiseRunner:I AndroidRuntime:E)
        if grep -q "$1" <<< "$result"; then return; fi
        sleep 0.5
    done
    echo "Expected $1" >&2; echo "$result" >&2; exit 1
}
adb_runner root >/dev/null
adb_runner wait-for-device
api=$(adb_runner shell getprop ro.build.version.sdk | tr -d '\r')
for variant in unguarded guarded; do
    options=("$@")
    if [[ $variant == unguarded ]]; then options+=(-Punguarded); fi
    "${GRADLE:-gradle}" -q :app:assembleDebug ${options[@]+"${options[@]}"}
    adb_runner install -r app/build/outputs/apk/debug/app-debug.apk >/dev/null
    adb_runner shell am force-stop "$package"
    adb_runner shell am start -W -n "$package/io.jasper.wortise.BatteryRunner" >/dev/null
    pid=$(adb_runner shell pidof "$package" | tr -d '\r')
    [[ "$pid" =~ ^[0-9]+$ ]]
    wait_for READY
    apk=$(adb_runner shell pm path "$package" | tr -d '\r' | sed -n 's/^package://p' | head -1)
    adb_runner shell "CLASSPATH=$apk app_process / io.jasper.wortise.BatteryBroadcast $package" | grep -qx "sent"
    if [[ $variant == unguarded ]]; then
        wait_for 'at com.fyber.inneractive.sdk.bidder'
        grep -q 'Duplicate key in ArrayMap: invalid_charger' <<< "$result"
        echo "PASS crash reproduced without the guard, API $api"
    else
        wait_for 'PASS battery guard'
        if grep -q FATAL <<< "$result"; then echo "$result" >&2; exit 1; fi
        echo "PASS battery guard, API $api"
    fi
done
