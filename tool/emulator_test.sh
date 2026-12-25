#!/usr/bin/env bash
# Prova della fotocamera live su emulatore (in CI).
set -o pipefail
# Alla fine chiude i processi di supporto, altrimenti la build resta appesa.
finish() {
  pkill -f 'tail -n +1 -F x.log'
  pkill -f 'adb logcat -v raw'
  kill "$GRANT" 2>/dev/null
  true
}
trap finish EXIT
flutter build apk --debug --target-platform android-x64 >build.log 2>&1 || { tail -30 build.log; }
# Il permesso della fotocamera viene dato appena l'app è installata.
( for _ in $(seq 1 600); do
    adb shell pm grant dev.dwatchlab.d_watch_lab android.permission.CAMERA >/dev/null 2>&1
    sleep 1
  done ) >/dev/null 2>&1 &
GRANT=$!
# Cattura le anteprime quando il test le annuncia.
mkdir -p shots
adb shell settings put global hide_error_dialogs 1
: > x.log
adb logcat -c
( { adb logcat -v raw & tail -n +1 -F x.log; } | grep --line-buffered -o 'SHOT:[a-z0-9-]*' \
  | while IFS=: read -r _ n; do
      [ -s "shots/$n.png" ] && continue
      sleep 1; adb exec-out screencap -p </dev/null > "shots/$n.png"
    done ) >/dev/null 2>&1 &
if ! timeout 1200 flutter test integration_test/live_camera_test.dart -d emulator-5554 --reporter expanded 2>&1 | tee x.log; then
  { grep -n -i -E 'error|failed|exception|Expected|Actual|\.dart:[0-9]+' x.log | tail -30
    adb logcat -d | grep -i -E 'FATAL|mlkit|CameraX|flutter' | tail -20; } \
    | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"} {print}' > err.txt
  echo "::error title=emulator::$(cat err.txt)"
  exit 1
fi
echo "::notice title=emulator::fotocamera live ok"
