#!/bin/bash
set -euo pipefail
fixture="$(mktemp -d "${TMPDIR:-/tmp}/tgextrafe-copy-abi.XXXXXX")"
swiftc -module-name Postbox -emit-library -emit-module scripts/copy-protection-postbox-fixture.swift -emit-module-path "$fixture/Postbox.swiftmodule" -o "$fixture/libPostbox.dylib"
swiftc -module-name TelegramCore -emit-library -emit-module -I "$fixture" -L "$fixture" -lPostbox scripts/copy-protection-core-fixture.swift -emit-module-path "$fixture/TelegramCore.swiftmodule" -o "$fixture/libTelegramCore.dylib"
clang -fobjc-arc -I Sources/tgapiC/include -c Sources/tgapi/NativeCopyProtection.m -o "$fixture/copy.o"
clang -fobjc-arc -c Sources/tgapi/NativeScheduleBootstrap.m -o "$fixture/rebind.o"
clang -c scripts/copy-protection-bootstrap-fixture.m -o "$fixture/bootstrap.o"
for optimization in -Onone -O; do
  swiftc "$optimization" -parse-as-library -I "$fixture" -I Sources/tgapiC/include Sources/tgapi/BrandMigration.swift scripts/test-copy-protection-abi.swift "$fixture/copy.o" "$fixture/rebind.o" "$fixture/bootstrap.o" -L "$fixture" -lTelegramCore -lPostbox -Xlinker -rpath -Xlinker "$fixture" -o "$fixture/test"
  "$fixture/test"
done
