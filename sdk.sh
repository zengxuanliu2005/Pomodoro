#!/bin/zsh -f
set -eu
cd "${0:A:h}"
umask 077
work="${POMODORO_BUILD_DIR:-$PWD/.build}"
mkdir -p "$work"/{tmp,modules,home,cache,config,security}
export TMPDIR="$work/tmp" HOME="$work/home" XDG_CACHE_HOME="$work/cache"
export CLANG_MODULE_CACHE_PATH="$work/modules" SWIFT_MODULECACHE_PATH="$work/modules"
opts=(--package-path "$PWD/Transport" --scratch-path "$work/spm"
      --cache-path "$work/cache" --config-path "$work/config"
      --security-path "$work/security" --disable-netrc --disable-keychain -j 4)
if [[ "${1:-}" != "resolve" ]];then opts+=(--force-resolved-versions);fi
exec /usr/bin/swift build "${opts[@]}" -c release -Xswiftc -Osize --product PlanTransport
