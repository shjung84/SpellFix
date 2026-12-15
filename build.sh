#!/bin/zsh
# 맞춤법검사.app 빌드 (애플 실리콘 + 인텔 범용)
# ./build.sh       → build/맞춤법검사.app
# ./build.sh dmg   → build/맞춤법검사.dmg 까지
set -e
cd "$(dirname "$0")"
APP="build/맞춤법검사.app"
OBJ="build/obj"
rm -rf "$APP" "$OBJ"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OBJ"

# 현재 CLT 는 인텔용 호환 라이브러리 미포함 → 인텔은 macOS 13 이상
for t in arm64:11.0 x86_64:13.0; do
  arch=${t%%:*}
  swiftc -O -target "$arch-apple-macos${t#*:}" Sources/*.swift -o "$OBJ/SpellFix-$arch" -framework AppKit -framework Carbon
done
lipo -create "$OBJ"/SpellFix-* -output "$APP/Contents/MacOS/SpellFix"
rm -rf "$OBJ"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>맞춤법검사</string>
  <key>CFBundleDisplayName</key><string>맞춤법검사</string>
  <key>CFBundleExecutable</key><string>SpellFix</string>
  <key>CFBundleIdentifier</key><string>com.jsh.spellfix</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.2</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSMinimumSystemVersionByArchitecture</key><dict><key>x86_64</key><string>13.0</string></dict>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "빌드 완료: $APP"

[[ "$1" == "dmg" ]] || exit 0

DMG="build/맞춤법검사.dmg"
STAGE="build/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/설치 안내.txt" <<'TXT'
1. 맞춤법검사.app 을 Applications 폴더로 끌어다 놓기
2. 응용 프로그램에서 맞춤법검사 실행
   - "확인되지 않은 개발자" 경고가 뜨면 '완료' 누르고
     시스템 설정 → 개인정보 보호 및 보안 → 맨 아래 '그래도 열기' → 암호 입력 → '열기'
   - 또는 터미널에서:
     xattr -dr com.apple.quarantine /Applications/맞춤법검사.app
3. 손쉬운 사용 권한 켜기
   시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 → 맞춤법검사 켬
   (목록에 없으면 + 눌러서 추가)
4. (선택) 시스템 설정 → 일반 → 로그인 항목에 추가하면 부팅 시 자동 실행

설치되면 화면 위 메뉴바에 abc 아이콘이 보임.
자세한 설명: https://github.com/shjung84/SpellFix

사용법: 아무 앱에서나 텍스트 선택 → ⌥⌘K → ↵ 적용 / esc 취소
        (캡컷처럼 텍스트 박스가 따로 있는 앱은 더블클릭해 편집 상태로 만든 뒤 ⌘A)
        교정 결과의 색칠된 부분을 클릭하면 그 부분만 원래대로

선택한 텍스트는 검사를 위해 네이버 맞춤법 검사기로 전송됨.
TXT
hdiutil create -volname "맞춤법검사" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
echo "DMG 완료: $DMG"
