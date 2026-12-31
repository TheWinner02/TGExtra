#!/bin/bash
set -euo pipefail

tools="${TGEXTRAFE_LINUX_TOOLS:?Set TGEXTRAFE_LINUX_TOOLS to the Linux toolchain directory}"
export THEOS="${THEOS:?Set THEOS to the Theos checkout}"
sdk="$THEOS/sdks/iPhoneOS16.5.sdk"
test -f "$sdk/usr/lib/swift/Swift.swiftmodule/arm64-apple-ios.swiftinterface"
mkdir -p "$tools"/{downloads,swift,darwin,resources/apinotes}

fetch() {
    local url="$1" digest="$2" file="$3"
    if [ -f "$file" ] && printf '%s  %s\n' "$digest" "$file" | sha256sum --status -c; then
        return
    fi
    curl -fsSL --retry 3 "$url" -o "$file.part"
    printf '%s  %s\n' "$digest" "$file.part" | sha256sum -c
    mv -f "$file.part" "$file"
}

swift_url=https://download.swift.org/swift-6.0.3-release/ubuntu2404/swift-6.0.3-RELEASE/swift-6.0.3-RELEASE-ubuntu24.04.tar.gz
if [ ! -x "$tools/swift/usr/bin/swiftc" ]; then
    fetch "$swift_url" 33e923609f6d89ee455af0a017ae4941ce16878c4940882cbf6a1656de294e8b "$tools/downloads/swift.tar.gz"
    tar -xzf "$tools/downloads/swift.tar.gz" --strip-components=1 -C "$tools/swift"
fi
if [ ! -x "$tools/darwin/bin/ld64.lld" ]; then
    fetch https://github.com/xtool-org/darwin-tools-linux-llvm/releases/download/v1.0.1/toolset-x86_64.tar.gz \
        58f567cbea08afb89aaee5ca0c2200e6c9fe7c014022fe380f0188e940d8d071 "$tools/downloads/darwin.tar.gz"
    tar -xzf "$tools/downloads/darwin.tar.gz" -C "$tools/darwin"
fi

notes=https://raw.githubusercontent.com/swiftlang/swift/swift-6.0.3-RELEASE/apinotes
fetch "$notes/Dispatch.apinotes" b354c48b4da0c515870e9e1c5280b0cb62e7cdb1302b91957048c17ff657481a "$tools/resources/apinotes/Dispatch.apinotes"
fetch "$notes/os.apinotes" 297defcedbf6f0077f29b0552871ce6d7c879b9323b20a64c861f49b48242f9f "$tools/resources/apinotes/os.apinotes"

bin="$THEOS/toolchain/linux/iphone/bin"
mkdir -p "$bin"
ln -sfn "$tools/swift/usr/bin/clang" "$bin/clang"
ln -sfn "$tools/swift/usr/bin/clang++" "$bin/clang++"
ln -sfn "$tools/darwin/bin/dsymutil" "$bin/dsymutil"
# LLD chooses its linker from argv[0]. Theos invokes a tool called ld.
printf '#!/bin/bash\nexec %q "$@"\n' "$tools/darwin/bin/ld64.lld" > "$bin/ld-wrapper"
chmod 755 "$bin/ld-wrapper"
mv -f "$bin/ld-wrapper" "$bin/ld"
bash "$(dirname "$0")/install-linux-ldid.sh" "$bin/ldid"
export PATH="$tools/swift/usr/bin:$tools/darwin/bin:$bin:$PATH"
ln -sfn "$sdk/usr/lib/swift" "$tools/resources/iphoneos"
ln -sfn "$(clang -print-resource-dir)" "$tools/resources/clang"

swiftc --version
make -j "${TGEXTRAFE_BUILD_JOBS:-2}" package ARCHS=arm64 FINALPACKAGE=1 STRIP=0 COLOR=0 \
    SWIFTBINPATH="$tools/swift/usr/bin" _THEOS_TARGET_SWIFT_RESOURCE_DIR="$tools/resources" \
    ADDITIONAL_LDFLAGS="-mlinker-version=1000" \
    ADDITIONAL_SWIFTFLAGS="-Xcc -isystem -Xcc $tools/resources/clang/include -module-cache-path $tools/module-cache" "$@"
