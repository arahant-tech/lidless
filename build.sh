#!/bin/bash
# Lidless 빌드 스크립트
#   ./build.sh           → build/Lidless.app 생성
#   ./build.sh install   → 빌드 후 /Applications 에 설치하고 실행
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Lidless.app"
TARGET="arm64-apple-macos13.0"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ 앱 컴파일"
swiftc -O -swift-version 5 -target "$TARGET" \
    Sources/*.swift \
    -o "$APP/Contents/MacOS/Lidless"

echo "▸ 아이콘 생성"
swiftc -O -swift-version 5 -target "$TARGET" \
    Sources/EyeIcon.swift Tools/IconMaker/main.swift \
    -o build/IconMaker
build/IconMaker build/AppIcon.iconset build/preview
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "▸ 서명(ad-hoc)"
codesign --force --sign - "$APP"

if [[ "${1:-}" == "install" ]]; then
    echo "▸ /Applications 에 설치"
    # 실행 중이면 정상 종료시켜 disablesleep 을 원래대로 돌려놓게 한다
    if pgrep -x Lidless >/dev/null; then
        pkill -TERM -x Lidless || true
        for _ in {1..20}; do pgrep -x Lidless >/dev/null || break; sleep 0.1; done
    fi
    rm -rf /Applications/Lidless.app
    cp -R "$APP" /Applications/
    open /Applications/Lidless.app
fi

echo "✓ 완료: $APP"
