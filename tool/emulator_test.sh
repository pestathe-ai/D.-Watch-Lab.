#!/usr/bin/env bash
# Prova della fotocamera live su emulatore (in CI).
set -o pipefail
flutter build apk --debug --target-platform android-x64 >build.log 2>&1 || { tail -30 build.log; }
# Il permesso della fotocamera viene dato appena l'app è installata.
( for _ in $(seq 1 600); do
    adb shell pm grant dev.dwatchlab.d_watch_lab android.permission.CAMERA >/dev/null 2>&1
    sleep 1
  done ) &
GRANT=$!
# Cattura le anteprime quando il test le annuncia.
mkdir -p shots
: > x.log
adb logcat -c
( { adb logcat -v raw & tail -n +1 -F x.log; } | grep --line-buffered -o 'SHOT:[a-z0-9-]*' \
  | while IFS=: read -r _ n; do
      [ -s "shots/$n.png" ] && continue
      sleep 1; adb exec-out screencap -p </dev/null > "shots/$n.png"
    done ) &
if ! timeout 1200 flutter test integration_test/live_camera_test.dart -d emulator-5554 --reporter expanded 2>&1 | tee x.log; then
  { grep -n -i -E 'error|failed|exception|Expected|Actual|\.dart:[0-9]+' x.log | tail -30
    adb logcat -d | grep -i -E 'FATAL|mlkit|CameraX|flutter' | tail -20; } \
    | sed 's/%/%25/g' | awk 'BEGIN{ORS="%0A"} {print}' > err.txt
  echo "::error title=emulator::$(cat err.txt)"
  kill $GRANT; exit 1
fi
kill $GRANT || true
echo "::notice title=emulator::fotocamera live ok"
