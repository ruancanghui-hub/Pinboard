#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source script/env.sh
mode="${1:-run}"
app="$PWD/dist/贴屏.app"
bin="$app/Contents/MacOS/Pinboard"
swift_flags=(-c debug)
case "$mode" in
    --release|--package) swift_flags=(-c release);;
    --smoke|run|--verify|--logs|--debug|--telemetry|--build) ;;
    *) echo "Use run, --build, --verify, --smoke, --release, --package, --debug, --logs, --telemetry"; exit 2;;
esac
if [[ "$mode" != --package && "$mode" != --build ]]; then
    # Stop only this workspace's process. Let AppKit save pending edits first.
    for pid in $(pgrep -x Pinboard || true); do
        if [[ "$(ps -p "$pid" -o command=)" == "$bin"* ]]; then
            kill -TERM "$pid" || true
            sleep 0.5
        fi
    done
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ "$mode" == --package ]]; then
    for arch in arm64 x86_64; do
        swiftpin build -c release --triple "$arch-apple-macosx14.0"
        target="$(swiftpin build -c release --triple "$arch-apple-macosx14.0" --show-bin-path)"
        cp "$target/Pinboard" ".build/Pinboard-$arch"
    done
    /usr/bin/lipo -create .build/Pinboard-arm64 .build/Pinboard-x86_64 -output "$bin"
else
    swiftpin build "${swift_flags[@]}"
    cp "$(swiftpin build "${swift_flags[@]}" --show-bin-path)/Pinboard" "$bin"
fi
chmod +x "$bin"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Pinboard.icns "$app/Contents/Resources/"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign "${PINBOARD_IDENTITY:--}" --options runtime --entitlements Resources/Pinboard.entitlements "$app"
/usr/bin/codesign --verify --deep --strict --verbose=1 "$app"
case "$mode" in
    --package)
        /usr/bin/lipo -archs "$bin"
        /usr/bin/ditto -c -k --keepParent --norsrc "$app" dist/Pinboard-Mac.zip
        ;;
    --build) ;;
    --verify)
        /usr/bin/open -n "$app"
        sleep 2
        pgrep -x Pinboard
        ;;
    --smoke)
        /usr/bin/open -n -W "$app" --args --pinboard-smoke
        cat "${TMPDIR}/Pinboard-selfcheck.log"
        ;;
    --debug) lldb -- "$bin";;
    --logs) /usr/bin/open -n "$app"; /usr/bin/log stream --info --style compact --predicate 'process == "Pinboard"';;
    --telemetry) /usr/bin/open -n "$app"; /usr/bin/log stream --info --style compact --predicate 'subsystem == "app.nightelf.Pinboard"';;
    *) /usr/bin/open -n "$app";;
esac
