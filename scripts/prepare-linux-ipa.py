"""Inject the Linux-built TGExtraFE sideload package into an arm64 IPA."""

import argparse
import copy
import io
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import tarfile
import tempfile
import zipfile
from pathlib import Path, PurePosixPath


SUPPORT = "Library/Application Support/TGExtraFE/"
DYLIBS = {
    "libTGExtraFE.dylib": "Library/MobileSubstrate/DynamicLibraries/TGExtraFE.dylib",
    "SideloadFix.dylib": SUPPORT + "Sideload/SideloadFix.dylib",
    "NSEFix.dylib": SUPPORT + "Sideload/NSEFix.dylib",
}
EXTRA_PATCH = "@rpath/zxPluginsInject.dylib"
LEGACY_TWEAK_FILES = {"TGExtra.dylib", "libTGExtra.dylib"}


def read_package(deb):
    version = subprocess.check_output(["dpkg-deb", "-f", deb, "Version"], text=True).strip()
    stream = subprocess.check_output(["dpkg-deb", "--fsys-tarfile", deb])
    with tarfile.open(fileobj=io.BytesIO(stream)) as archive:
        files = {m.name.removeprefix("./"): m for m in archive if m.isfile()}
        data = {name: archive.extractfile(files[path]).read() for name, path in DYLIBS.items()}
        resources = {
            path.removeprefix(SUPPORT): archive.extractfile(member).read()
            for path, member in files.items() if path.startswith(SUPPORT + "TGExtraFE.bundle/")
        }
    if "TGExtraFE.bundle/langs.json" not in resources:
        raise ValueError("TGExtraFE.bundle is missing from the package")
    return version, data, resources


def app_metadata(archive):
    names = archive.namelist()
    if len(set(names)) != len(names):
        raise ValueError("Duplicate paths in the IPA")
    for name in names:
        path = PurePosixPath(name)
        if path.is_absolute() or ".." in path.parts or "\\" in name:
            raise ValueError(f"Unexpected IPA path: {name}")
    plists = [name for name in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
    if len(plists) != 1:
        raise ValueError("Expected exactly one app in the IPA")
    info = plistlib.loads(archive.read(plists[0]))
    root = plists[0].removesuffix("/Info.plist")
    executable = info["CFBundleExecutable"]
    if not executable or PurePosixPath(executable).name != executable or executable in {".", ".."}:
        raise ValueError("Invalid app executable name")
    return root, f"{root}/{executable}", info


def load_commands(binary):
    if len(binary) < 32 or struct.unpack_from("<II", binary) != (0xfeedfacf, 0x0100000c):
        raise ValueError("Expected a thin arm64 executable")
    subtype, _, count, size = struct.unpack_from("<4I", binary, 8)
    if subtype & 0xff not in (0, 1) or size > len(binary) - 32:
        raise ValueError("Unsupported arm64 subtype or load command size")
    offset, end = 32, 32 + size
    dylibs, cryptids = [], []
    for _ in range(count):
        if offset + 8 > end:
            raise ValueError("Truncated load command")
        command, length = struct.unpack_from("<II", binary, offset)
        if length < 8 or offset + length > end:
            raise ValueError("Invalid load command")
        if command in (0xc, 0x80000018, 0x8000001f, 0x80000023):
            if length < 24:
                raise ValueError("Truncated dylib command")
            name_offset = struct.unpack_from("<I", binary, offset + 8)[0]
            if not 24 <= name_offset < length:
                raise ValueError("Invalid dylib name offset")
            dylibs.append(binary[offset + name_offset:offset + length].split(b"\0", 1)[0].decode())
        if command in (0x21, 0x2c):
            if length < 20:
                raise ValueError("Truncated encryption command")
            cryptids.append(struct.unpack_from("<I", binary, offset + 16)[0])
        offset += length
    if offset != end:
        raise ValueError("Inconsistent Mach-O load commands")
    return dylibs, cryptids


def copy_archive(source, target, executable, patched, additions):
    with zipfile.ZipFile(target, "x", compression=zipfile.ZIP_DEFLATED) as result:
        for record in source.infolist():
            if record.filename == executable:
                result.writestr(copy.copy(record), patched)
            else:
                with source.open(record) as src, result.open(copy.copy(record), "w") as dst:
                    shutil.copyfileobj(src, dst)
        for name, data in additions.items():
            entry = zipfile.ZipInfo(name)
            entry.compress_type = zipfile.ZIP_DEFLATED
            executable_mode = 0o755 if name.endswith(".dylib") else 0o644
            entry.external_attr = (stat.S_IFREG | executable_mode) << 16
            result.writestr(entry, data)


def prepare(base, deb, output):
    version, libraries, resources = read_package(deb)
    output.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(base) as archive, tempfile.TemporaryDirectory(dir=output) as temp:
        root, executable, info = app_metadata(archive)
        name_parts = (info["CFBundleIdentifier"], info["CFBundleShortVersionString"], version)
        if any(not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._+~-]*", part) for part in name_parts):
            raise ValueError("Unexpected app or tweak version")
        bundle_id, app_version, tweak_version = name_parts
        binary = archive.read(executable)
        existing, encrypted = load_commands(binary)
        if any(encrypted):
            raise ValueError("The workflow needs a decrypted IPA")
        expected = [f"@executable_path/Frameworks/{name}" for name in libraries]
        additions = {f"{root}/Frameworks/{name}": data for name, data in libraries.items()}
        additions.update({f"{root}/{name}": data for name, data in resources.items()})
        legacy_installed = any(PurePosixPath(name).name in LEGACY_TWEAK_FILES for name in existing)
        legacy_resources = f"{root}/TGExtra.bundle/langs.json" in archive.NameToInfo
        if (legacy_installed or legacy_resources or
                any(path in archive.NameToInfo for path in additions) or
                set(expected + [EXTRA_PATCH]) & set(existing)):
            raise ValueError("The IPA already contains TGExtraFE or sideload patches")

        scratch = Path(temp)
        app = scratch / "app"
        app.write_bytes(binary)
        for name in expected:
            subprocess.run(["insert_dylib", "--all-yes", "--inplace", name, app], check=True)
        subprocess.run(["ldid", "-S", app], check=True)
        patched = scratch / "patched.ipa"
        copy_archive(archive, patched, executable, app.read_bytes(), additions)
        subprocess.run(["ipapatch", "--input", patched, "--inplace", "--noconfirm"], check=True)

        with zipfile.ZipFile(patched) as result:
            dylibs, _ = load_commands(result.read(executable))
            if [name for name in dylibs if name in expected] != expected or EXTRA_PATCH not in dylibs:
                raise ValueError("Unexpected patched dylib load commands")
            if any(result.read(path) != data for path, data in additions.items()):
                raise ValueError("Unexpected patched package contents")
            result.getinfo(f"{root}/Frameworks/zxPluginsInject.dylib")

        target = output / f"{bundle_id}-{app_version}-TGExtraFE-{tweak_version}-Linux-arm64.ipa"
        patched.replace(target)
        print(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("deb", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    prepare(args.base, args.deb, args.output)


if __name__ == "__main__":
    main()
