#!/bin/bash
# Run after swift package resolve and CodeQL initialization. Xcode 26 crashes
# generating machine code for SettingsView, so trace type checking instead.
set -euo pipefail
cd "$(dirname "$0")/.."
sources_root="$PWD/Sources"

modules="$(mktemp -d)"
trap 'rm -rf "$modules"' EXIT
framework="$PWD/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
if [[ ! -d "$framework/Sparkle.framework" ]]; then
    echo "Missing Sparkle.framework in $framework. Run swift package resolve --force-resolved-versions." >&2
    exit 1
fi

compiler="$(xcrun --find swiftc)"
# One batch per target keeps every primary file while reducing traced frontend
# invocations. Keep any intermediate .swiftmodule files in the temporary directory.
cd "$modules"
flags=(-sdk "$(xcrun --sdk macosx --show-sdk-path)" -swift-version 6
       -enable-batch-mode -driver-batch-count 1
       -target arm64-apple-macosx26.0 -D SWIFT_PACKAGE -D DEBUG -I "$modules" -F "$framework")
checked=()

check_target() {
    local target="$1" kind="$2"
    shift 2
    local module="${target//-/_}"
    local sources=("$sources_root/$target"/*.swift)
    local args=("${flags[@]}" -module-name "$module" "$@")
    echo "Checking $target (Swift files: ${#sources[@]})"
    if [[ "$kind" == library ]]; then
        # Downstream targets import these modules.
        args+=(-parse-as-library)
        "$compiler" "${args[@]}" -emit-module -emit-module-path "$modules/$module.swiftmodule" "${sources[@]}"
    fi
    "$compiler" "${args[@]}" -typecheck "${sources[@]}"
    checked+=("${sources[@]}")
}

# Mirror Package.swift in dependency order.
check_target NabboCore library
check_target NabboUI library -default-isolation MainActor
check_target Nabbo executable -default-isolation MainActor
check_target nabbo-check executable

if ! diff -u <(find "$sources_root" -name '*.swift' -type f | sort) <(printf '%s\n' "${checked[@]}" | sort); then
    echo "Update scripts/codeql-swift.sh to cover every Swift file under Sources." >&2
    exit 1
fi
