#!/bin/bash
# 只在独立目录中启动一次性菜单栏测试程序，不访问用户的截图或偏好设置。
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/Signing.sh
mkdir -p .build
sandbox=$(mktemp -d "$PWD/.build/install-test.XXXXXXXX")
id="local.qingjie.install-test.$(uuidgen)"
current="$sandbox/installed/测试.app"
stage="$sandbox/staged/测试.app"
mkdir -p "$sandbox/installed" "$sandbox/staged"
cat > "$sandbox/fixture.swift" <<'SWIFT'
import AppKit
if Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "3" { exit(1) }
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
SWIFT
swiftc "$sandbox/fixture.swift" -o "$sandbox/fixture"
swiftc Tools/Install.swift -o "$sandbox/install"
cat > "$sandbox/state.swift" <<'SWIFT'
import AppKit
let path = URL(fileURLWithPath: CommandLine.arguments[1])
let id = CommandLine.arguments[2]
func processes() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
}
let command = CommandLine.arguments[3]
if command == "start" {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    NSWorkspace.shared.openApplication(at: path, configuration: config) { _, error in
        if let error { print(error.localizedDescription); exit(1) }
    }
} else if command == "stop" {
    for p in processes() { _ = p.terminate() }
}
let deadline = Date().addingTimeInterval(8)
repeat {
    if command == "stop" {
        if processes().isEmpty { exit(0) }
    } else if let p = processes().first, p.isFinishedLaunching {
        print(p.processIdentifier)
        exit(0)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
} while Date() < deadline
exit(1)
SWIFT
swiftc "$sandbox/state.swift" -o "$sandbox/state"
function fixture_state() { "$sandbox/state" "$current" "$id" "$1"; }
function cleanup_fixture() {
    fixture_state stop && rm -rf -- "$sandbox"
}
trap cleanup_fixture EXIT

function prepare_fixture() {
    mkdir -p "$stage/Contents/MacOS"
    cp "$sandbox/fixture" "$stage/Contents/MacOS/QingJie"
    cp Info.plist "$stage/Contents/"
    plutil -replace CFBundleIdentifier -string "$id" "$stage/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$1" "$stage/Contents/Info.plist"
    plutil -replace CFBundleShortVersionString -string "0.0.$1" "$stage/Contents/Info.plist"
    codesign --force --sign - "$stage"
}
function assert_installed() {
    codesign --verify --strict "$current"
    [[ "$(plutil -extract CFBundleVersion raw "$current/Contents/Info.plist")" == "$1" ]]
}
prepare_fixture 1
"$sandbox/install" "$stage" "$current"
assert_installed 1
ditto "$current" "$sandbox/clone.app"
check_signature_pair "$current" "$sandbox/clone.app"
prepare_fixture 2
if check_signature_pair "$current" "$stage" 2>"$sandbox/negative.log"; then exit 1; fi
grep -q '签名身份不兼容' "$sandbox/negative.log"
echo "PASS 同一构建签名互认，不同临时签名不能互认"
pid=$(fixture_state start)
"$sandbox/install" "$stage" "$current"
assert_installed 2
[[ $(fixture_state status) != "$pid" ]]
echo "PASS 原位替换并后台重启测试程序"
prepare_fixture 3
if "$sandbox/install" "$stage" "$current" 2>"$sandbox/rollback.log"; then exit 1; fi
cat "$sandbox/rollback.log"
assert_installed 2
fixture_state status >/dev/null
echo "PASS 新版本无法启动时恢复并重启原版"
