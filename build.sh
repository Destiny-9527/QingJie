#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build dist
target="$(uname -m)-apple-macosx15.0"
flags=(-swift-version 5 -target "$target" -O -whole-module-optimization -parse-as-library)
if [[ "${1:-}" == "test" ]]; then
    swiftc "${flags[@]}" -D TESTING Sources/*.swift Tests/*.swift -o .build/Tests
    if [[ "${2:-}" == "--integration" ]]; then
        python3 Tests/LocalService.py
    else
        .build/Tests
    fi
    exit
fi
source Tools/Signing.sh
if [[ $# -eq 0 ]]; then set -- update; fi
case "$1" in
    update|verify-signing) identity=$(select_development_identity) ;;
    preview) ;;
    *) echo "用法：./build.sh [update | verify-signing | preview | test [--integration]]" >&2; exit 2 ;;
esac

work=$(mktemp -d "$PWD/.build/update.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
app="$work/轻截.app"
installed="$PWD/dist/轻截.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
if [[ ! -f .build/AppIcon.icns || Tools/Icon.swift -nt .build/AppIcon.icns ]]; then
    mkdir -p .build/AppIcon.iconset
    swift Tools/Icon.swift
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
swiftc "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/QingJie"
cp .build/AppIcon.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"

if [[ "$1" == preview ]]; then
    plutil -replace CFBundleIdentifier -string "$bundle_id.preview" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
    mkdir -p .build/preview
    ditto "$app" .build/preview/轻截.app
    codesign --verify --strict .build/preview/轻截.app
    echo "已生成临时测试版 .build/preview/轻截.app，未替换正式应用。"
    exit 0
fi

sign_development_app "$app" "$identity"
if [[ -d "$installed" ]]; then
    codesign --verify --strict -R="identifier \"$bundle_id\"" "$installed"
    signature=$(codesign -dvv "$installed" 2>&1)
    if grep -qx 'Signature=adhoc' <<< "$signature"; then
        echo "首次从临时签名迁移。macOS 可能要求重新允许屏幕录制和钥匙串访问。"
    else
        check_signature_pair "$installed" "$app"
    fi
fi

# 首次切换用不同构建号的签名副本模拟下一次更新，不启动副本、不访问用户屏幕。
if [[ "$1" == verify-signing || ! -f "$identity_file" ]]; then
    probe="$work/probe.app"
    ditto "$app" "$probe"
    build=$(plutil -extract CFBundleVersion raw Info.plist)
    plutil -replace CFBundleVersion -string "$((build + 1))" "$probe/Contents/Info.plist"
    sign_development_app "$probe" "$identity"
    check_signature_pair "$app" "$probe"
    if [[ "$1" == verify-signing ]]; then
        echo "签名自检完成，尚未安装。"
        exit 0
    fi
fi

package="轻截-macOS-$(uname -m).zip"
ditto -c -k --keepParent --norsrc "$app" "$work/$package"
if [[ -d "$installed" ]]; then
    ditto -c -k --keepParent --norsrc "$installed" "$work/previous.zip"
    mv -f "$work/previous.zip" .build/previous-release.zip
fi
swift Tools/Install.swift "$app" "$installed"
mv -f "$work/$package" "dist/$package"
printf '%s\n' "$identity" > "$identity_file"
du -sh "$installed"
