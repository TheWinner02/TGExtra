#!/bin/bash
set -euo pipefail
fixture="$(mktemp -d "${TMPDIR:-/tmp}/tgextrafe-network-abi.XXXXXX")"
mkdir -p "$fixture/native" "$fixture/stub"
swiftc -module-name SwiftSignalKit -emit-library -emit-module scripts/disposable-abi-fixture.swift -emit-module-path "$fixture/native/SwiftSignalKit.swiftmodule" -o "$fixture/native/libSwiftSignalKit.dylib"
target="$(uname -m)-apple-macosx14.0"
sed "s/arm64-apple-ios14.0/$target/g" Sources/SwiftStubs/SwiftSignalKit.swiftmodule/arm64-apple-ios.swiftinterface > "$fixture/stub/SwiftSignalKit.swiftinterface"
clang -g -fobjc-arc -I Sources/tgapiC/include -c Sources/tgapi/NetworkServiceHooks.m -o "$fixture/service-hooks.o"
clang -fobjc-arc -I Sources/tgapiC/include -c scripts/network-policy-abi-fixture.m -o "$fixture/policy.o"
for layout in legacy extended wrong-type extra-field; do
  definitions=(-D NETWORK_INFO_LEGACY)
  case "$layout" in
    extended) definitions=(-D NETWORK_INFO_EXTENDED) ;;
    wrong-type) definitions=(-D NETWORK_INFO_EXTENDED -D NETWORK_INFO_WRONG_TYPE) ;;
    extra-field) definitions=(-D NETWORK_INFO_EXTENDED -D NETWORK_INFO_EXTRA_FIELD) ;;
  esac
  swiftc -g "${definitions[@]}" -module-name TelegramCore -emit-library -emit-module -I "$fixture/native" -L "$fixture/native" -lSwiftSignalKit scripts/network-service-abi-fixture.swift -emit-module-path "$fixture/native/TelegramCore.swiftmodule" -o "$fixture/native/libTelegramCore.dylib"
  for optimization in -Onone -O; do
    echo "Testing native network ABI: $layout with $optimization"
    executable="$fixture/test$optimization"
    # Consumers do not import the producer's TelegramCore module. Reuse the
    # same binaries against all four dylibs, as happens across client updates.
    if [ "$layout" = legacy ]; then
      swiftc -g "$optimization" -parse-as-library -I "$fixture/stub" -I Sources/tgapiC/include Sources/tgapi/NativeValueAccess.swift Sources/tgapi/NativeAccountNetwork.swift Sources/tgapi/NativeNetworkServices.swift scripts/test-network-service-abi.swift "$fixture/service-hooks.o" "$fixture/policy.o" -L "$fixture/native" -lTelegramCore -lSwiftSignalKit -Xlinker -rpath -Xlinker "$fixture/native" -o "$executable"
    fi
    set +e
    "$executable"
    result=$?
    set -e
    if [ "$result" -ne 0 ]; then
      xcrun lldb --batch -o run -k "thread backtrace all" -k "register read" -- "$executable" || true
      exit "$result"
    fi
  done
done
