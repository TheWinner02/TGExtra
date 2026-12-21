"""Read the TLS1/v3 protocol table embedded in a supplied decrypted IPA.

This inspects IDs and field descriptions, without executing the app. It does
not validate runtime hook dispatch or server behaviour. Field storage offsets
in the native table are NOT offsets in a serialized network message.
"""
import argparse
import importlib.util
import json
import struct
import sys
import zipfile
import zlib
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("macho_schema_audit", Path(__file__).with_name("macho-audit.py"))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)


def decode_table(data):
    if len(data) < 72 or data[:4] != b"TLS1": raise ValueError("not a TLS1 table")
    h = struct.unpack_from("<18I", data)
    if h[1] != 3: raise ValueError("unsupported TLS1 version")
    if not (h[4] == len(data) and h[12] == 72 and
            h[13] == h[12] + h[5] * 12 and h[14] == h[13] + h[9] * 4 and
            h[15] == h[14] + h[6] * 28 and h[16] == h[15] + h[8] * 20 and
            h[10] == h[16] + h[7] * 28 and len(data) == h[10] + h[11]):
        raise ValueError("inconsistent TLS1 section bounds")

    def text(offset):
        if not 0 <= offset < h[11]: raise ValueError("invalid schema string")
        start = h[10] + offset
        end = data.find(b"\0", start)
        if end < 0: raise ValueError("unterminated schema string")
        return data[start:end].decode("utf-8")

    def fields(first, count):
        if first + count > h[8]: raise ValueError("invalid schema field range")
        result = []
        for index in range(first, first + count):
            raw = struct.unpack_from("<5I", data, h[15] + index * 20)
            result.append(dict(name=text(raw[0]), descriptor=list(raw[1:])))
        return result

    types = []
    for index in range(h[5]):
        r = struct.unpack_from("<3I", data, h[12] + index * 12)
        if r[1] + r[2] > h[9]: raise ValueError("invalid schema type range")
        types.append(text(r[0]))
    constructors = []
    for index in range(h[6]):
        r = struct.unpack_from("<7I", data, h[14] + index * 28)
        constructors.append(dict(name=text(r[0]), id=r[1], fields=fields(r[3], r[4])))
    functions = []
    for index in range(h[7]):
        r = struct.unpack_from("<7I", data, h[16] + index * 28)
        functions.append(dict(name=text(r[0]), id=r[1], fields=fields(r[2], r[3]),
                              result=fields(r[4], 1)[0]))
    return dict(format="TLS1/v3", types=types, constructors=constructors, functions=functions)


def inspect(ipa):
    with zipfile.ZipFile(ipa) as archive:
        path = next(n for n in archive.namelist() if n.endswith("/TelegramCoreFramework"))
        image = audit.MachO(archive.read(path), path)
        for section in image.sections:
            if section["name"] != "__const": continue
            data = image.data[section["off"]:section["off"] + section["size"]]
            for magic in (b"\x78\x01", b"\x78\x9c", b"\x78\xda"):
                start = 0
                while True:
                    pos = data.find(magic, start)
                    if pos < 0: break
                    start = pos + 1
                    try:
                        decoder = zlib.decompressobj()
                        decoded = decoder.decompress(data[pos:], 4 * 1024 * 1024)
                        if not decoder.eof or not decoded.startswith(b"TLS1"): continue
                        result = decode_table(decoded)
                        result.update(image=path, compressedOffset=section["off"] + pos,
                                      decodedSize=len(decoded))
                        return result
                    except (zlib.error, ValueError, UnicodeError, struct.error): continue
    raise ValueError("no supported embedded native schema found")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = inspect(args.ipa)
    if args.output: args.output.write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(f"{result['format']}: {len(result['constructors'])} constructors, "
          f"{len(result['functions'])} functions; decoded {result['decodedSize']} bytes. "
          "Static inspection only.")
