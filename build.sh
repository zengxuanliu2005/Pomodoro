#!/bin/zsh -f
# The default creates a signed, portable bundle. It does not touch any installed app.
set -eu
umask 077
cd "${0:A:h}"
work="${POMODORO_BUILD_DIR:-$PWD/.build}"
mkdir -p "$work"/{tmp,modules,home}
work="${work:A}"
export TMPDIR="$work/tmp" HOME="$work/home" CLANG_MODULE_CACHE_PATH="$work/modules" SWIFT_MODULECACHE_PATH="$work/modules"
flags=(-parse-as-library -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "$work/modules" -file-prefix-map "$PWD=Sources")
mode="${1:-release}"
if [[ "$mode" == "migration" ]];then
  exec /usr/bin/swiftc "${flags[@]}" -D MIGRATION Sources/{Models,Rules,TaskActions,Database,FocusModels}.swift Tools/Migrate.swift -o "$work/Migrate"
fi
sdk="$work/spm/release"
for input in Transport/{Package.swift,Package.resolved} Transport/Sources/PlanTransport/*.swift; do
  if [[ ! -f "$sdk/libPlanTransport.a" || "$input" -nt "$sdk/libPlanTransport.a" ]];then
    POMODORO_BUILD_DIR="$work" ./sdk.sh
    break
  fi
done
if [[ "$mode" == release || "$mode" == check || "$mode" == preview ]];then
  sparkle="$work/sparkle-2.11.0"
  if [[ ! -d "$sparkle/Sparkle.framework" ]];then
    archive="$work/Sparkle.tar.xz"
    digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
    if [[ ! -f "$archive" ]];then
      curl -fLsS --retry 3 https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o "$archive.part"
      mv "$archive.part" "$archive"
    fi
    print -r -- "$digest  $archive" | shasum -a 256 -c -
    stage=$(mktemp -d "$work/sparkle-XXXXXXXX")
    tar -xf "$archive" -C "$stage" Sparkle.framework LICENSE bin
    mv "$stage" "$sparkle"
  fi
  flags+=(-D UPDATES -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi
# Load conformance-only objects (e.g. Atomics.Bool) before dead stripping.
flags+=(-I "$sdk/Modules" -L "$sdk" -Xlinker -force_load -Xlinker "$sdk/libPlanTransport.a" -Xlinker -dead_strip)
for inc in "$work"/spm/checkouts/*/Sources/{C*,_AtomicsShims}/include(N/);do
  if [[ -f "$inc/module.modulemap" ]];then flags+=(-I "$inc");fi
done
case "$mode" in
  check) exec /usr/bin/swiftc "${flags[@]}" -typecheck Sources/*.swift ;;
  test|compile-tests)
    /usr/bin/swiftc "${flags[@]}" -D UNIT_TEST Sources/*.swift Tests/*.swift -o "$work/Tests"
    if [[ "$mode" == "test" ]];then exec "$work/Tests"; fi
    exit 0 ;;
  preview) bundle="番茄钟预览"; flags+=(-D PREVIEW -Osize -whole-module-optimization -Xlinker -no_exported_symbols) ;;
  release) bundle="番茄钟"; flags+=(-Osize -whole-module-optimization -Xlinker -no_exported_symbols) ;;
  *) echo "Usage: build.sh [check|test|preview|migration|release]" >&2; exit 2 ;;
esac
# Always build a fresh bundle. Never pick up files from a previous build.
dir=$(mktemp -d "$work/$mode-XXXXXXXX")
app="$dir/$bundle.app"
res="$app/Contents/Resources"
exe="$app/Contents/MacOS/Pomodoro"
mkdir -p "$res"/{ThirdParty,Web} "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
if [[ "$mode" == "preview" ]];then
  /usr/bin/plutil -replace CFBundleIdentifier -string 'local.pomodoro.swiftui.v2preview' "$app/Contents/Info.plist"
  /usr/bin/plutil -replace SUEnableAutomaticChecks -bool false "$app/Contents/Info.plist"
  /usr/bin/plutil -replace CFBundleName -string "$bundle" "$app/Contents/Info.plist"
fi
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$res/ThirdParty/Sparkle.txt"
cp LICENSE "$res/LICENSE.txt"
cp Resources/Pomodoro.icns "$res/"
cp Web/{index.html,style.css,app.js,bridge.js,tree.js,calendar.js,summary.js,tomato.svg} "$res/Web/"
for dependency in OpenAI swift-openapi-runtime swift-http-types swift-nio swift-atomics swift-collections swift-system;do
  repo="$work/spm/checkouts/$dependency"
  cp "$repo"/LICENSE*(N[1]) "$res/ThirdParty/$dependency.txt"
  if [[ -f "$repo/NOTICE.txt" ]];then cp "$repo/NOTICE.txt" "$res/ThirdParty/$dependency-NOTICE.txt";fi
done
/usr/bin/swiftc "${flags[@]}" Sources/*.swift -o "$exe"
/usr/bin/strip -S -x "$exe"
/usr/bin/codesign --force --sign - --options runtime --entitlements LocalBuild.entitlements --timestamp=none "$app"
/usr/bin/codesign --verify --strict --deep "$app"
print -r -- "$app" > "$work/$mode.path"
print -r -- "$app"
