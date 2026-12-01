#!/bin/bash
set -euo pipefail
fixture="$(mktemp -d "${TMPDIR:-/tmp}/tgextra-network-abi.XXXXXX")"
mkdir -p "$fixture/native" "$fixture/stub"
swiftc -module-name SwiftSignalKit -emit-library -emit-module scripts/disposable-abi-fixture.swift -emit-module-path "$fixture/native/SwiftSignalKit.swiftmodule" -o "$fixture/native/libSwiftSignalKit.dylib"
swiftc -g -module-name TelegramCore -emit-library -emit-module -I "$fixture/native" -L "$fixture/native" -lSwiftSignalKit scripts/network-service-abi-fixture.swift -emit-module-path "$fixture/native/TelegramCore.swiftmodule" -o "$fixture/native/libTelegramCore.dylib"
swiftc -module-name TelegramCore -emit-ir -I "$fixture/native" scripts/network-service-abi-fixture.swift -o "$fixture/native.ll"
python3 - "$fixture/native.ll" <<'PY'
import sys
for line in open(sys.argv[1]):
    if line.startswith("define ") and "NetworkEngineRequest" in line:
        print("Native fixture LLVM signature:", line.strip(), flush=True)
PY
target="$(uname -m)-apple-macosx14.0"
sed "s/arm64-apple-ios14.0/$target/g" Sources/SwiftStubs/SwiftSignalKit.swiftmodule/arm64-apple-ios.swiftinterface > "$fixture/stub/SwiftSignalKit.swiftinterface"
clang -g -fobjc-arc -I Sources/tgapiC/include -c Sources/tgapi/NetworkServiceHooks.m -o "$fixture/service-hooks.o"
clang -S -emit-llvm -fobjc-arc -I Sources/tgapiC/include Sources/tgapi/NetworkServiceHooks.m -o "$fixture/bridge.ll"
python3 - "$fixture/bridge.ll" <<'PY'
import sys
inside = False
for line in open(sys.argv[1]):
    if line.startswith('define '):
        inside = '@TGExtraParseNetworkResponse(' in line
    if inside:
        print('Parser bridge LLVM:', line.strip(), flush=True)
PY
clang -fobjc-arc -I Sources/tgapiC/include -c scripts/network-policy-abi-fixture.m -o "$fixture/policy.o"
swiftc -g -parse-as-library -I "$fixture/stub" -I Sources/tgapiC/include Sources/tgapi/NativeValueAccess.swift Sources/tgapi/NativeAccountNetwork.swift Sources/tgapi/NativeNetworkServices.swift scripts/test-network-service-abi.swift "$fixture/service-hooks.o" "$fixture/policy.o" -L "$fixture/native" -lTelegramCore -lSwiftSignalKit -Xlinker -rpath -Xlinker "$fixture/native" -o "$fixture/test"
set +e
"$fixture/test"
result=$?
if [ "$result" -ne 0 ]; then
  xcrun lldb --batch -o run -k "thread backtrace all" -k "register read" -- "$fixture/test" || true
fi
exit "$result"
