# TGExtraFE

Telegram iOS Tweak (independent modification; not affiliated with Telegram). Package: `com.choco.tg`, name `TGExtraFE`.

## Build

- Toolchain: macOS only. Needs `make`, `ldid`, `swiftc`, `clang`, Xcode iOS SDK.
- Theos + patched SDKs are fetched from GitHub (CI uses `waruhachi/theos` and `waruhachi/sdks`), not git submodules. Set `THEOS` env var before building.
- `Package.swift` reads `.theos/spm_config`; run `make spm` first if using SwiftPM.
- Build a deb: `make clean package FINALPACKAGE=1 STRIP=0` (outputs `packages/com.choco.tg_*.deb`).
- CI package schemes (rootful / rootless / roothide) are set via `THEOS_PACKAGE_SCHEME=rootless|roothide`.

## Tests

- No single `make test` target. CI compiles each script individually, e.g.:
  `swiftc Sources/tgapi/AutomaticScheduleTiming.swift scripts/test-schedule-timing.swift -o out && out`
- Localizations: `swiftc scripts/test-localizations.swift -parse-as-library -o out && out` then `plutil -lint TGExtraFE.bundle/*.lproj/Localizable.strings`.
- Hook sources (`.xm`) are processed by Logos (`logos.pl generator=internal`), not compiled as normal ObjC++.

## Layout

- `Sources/tgapi` — Swift + Objective-C++ tweak code (hooks in `Hooks.xm`, `ManualReadHooks.xm`, `UIHooks.xm`).
- `Sources/tgapiC` — C/ObjC bridge (`Tweak.m`, `NetworkServiceHooks.m`, `include/Tweak.h`, `module.modulemap`), imported as `tgapiC` from Swift.
- `Sources/SwiftStubs` — `SwiftSignalKit`/`Postbox`/`TelegramCore` stub modules used for ABI tests.
- `scripts/*.swift` / `*.m` / `*.sh` — ABI and behavior tests run by CI.
- `TGExtraFE.bundle` — localized `Localizable.strings` + `langs.json` manifest; copied into `.deb` at stage time.
- `docs/swiftgram-13.2-compatibility.md` — Italian notes on Swiftgram 13.2 binary adaptation and device regression steps.

## CI

- `.github/workflows/build.yml`: runs ABI/behavior tests, then builds packages for rootful/rootless/roothide on push to `dev`, `workflow_dispatch`, or release publication. Uploads debs as artifacts.
- `.github/workflows/ipa.yml`: builds deb, injects into a decrypted IPA via `insert_dylib` + `ldid`, patches via `ipapatch`, optionally rolls release (`tag_name: release`).
