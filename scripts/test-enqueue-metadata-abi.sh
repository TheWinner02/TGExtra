#!/bin/bash
set -euo pipefail

fixture="$(mktemp -d "${TMPDIR:-/tmp}/tgextrafe-enqueue-abi.XXXXXX")"
trap 'rm -rf "$fixture"' EXIT

cat > "$fixture/TelegramCore.swift" <<'SWIFT'
public enum EnqueueMessage {
    case message(text: String)
    case forward(id: Int64)
}
SWIFT

accessor='_$s12TelegramCore14EnqueueMessageOMa'
swiftc -emit-library -emit-module -enable-library-evolution -module-name TelegramCore \
  -emit-module-path "$fixture/TelegramCore.swiftmodule" \
  -Xlinker -unexported_symbol -Xlinker "$accessor" \
  "$fixture/TelegramCore.swift" -o "$fixture/libTelegramCore.dylib"
if nm -gU "$fixture/libTelegramCore.dylib" | grep -F "$accessor"; then
  echo "Fixture unexpectedly exports the enqueue metadata accessor"
  exit 1
fi

cat > "$fixture/main.swift" <<'SWIFT'
import TelegramCore

precondition(TGExtraFEResolveEnqueueMessageMetadata() != nil)
let messages: [EnqueueMessage] = [.message(text: "hello"), .forward(id: 42)]
precondition(messages.count == 2)
precondition(Mirror(reflecting: messages[0]).children.first?.label == "message")
if case .forward(let id) = messages[1] {
    precondition(id == 42)
} else {
    preconditionFailure("Unexpected enum case")
}
SWIFT

clang -c Sources/tgapi/NativeEnqueueMetadata.m -o "$fixture/enqueue.o"
swiftc -I "$fixture" -L "$fixture" -lTelegramCore -Xlinker -rpath -Xlinker "$fixture" \
  Sources/tgapi/NativeEnqueueMetadata.swift "$fixture/main.swift" "$fixture/enqueue.o" -o "$fixture/test"
if nm -u "$fixture/test" | grep -F "$accessor"; then
  echo "Consumer still imports the enqueue metadata accessor"
  exit 1
fi
"$fixture/test"
