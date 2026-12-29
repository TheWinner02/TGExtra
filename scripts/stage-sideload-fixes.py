"""Stage the same two sideload libraries in local and CI packages."""

import argparse
import hashlib
from pathlib import Path


ASSETS = {
    "SideloadFix": "b7db2420f853f2f00300c54f3298cafda8cb72ff0fa3d44b36f7f57d21c1c44e",
    "NSEFix": "9fd2fb1dbb8e09e85f57d1a029bb7918778edbd561dff89eb80ebee8c5aad731",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    source = Path(__file__).resolve().parents[1] / "vendor" / "sideload"
    args.destination.mkdir(parents=True, exist_ok=True)
    for name, digest in ASSETS.items():
        filename = f"{name}.dylib"
        data = (source / filename).read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            raise SystemExit(f"{filename}: unexpected SHA-256 in vendor/sideload")
        (args.destination / filename).write_bytes(data)
        print(f"Staged {filename} (SHA-256 verified)")


if __name__ == "__main__":
    main()
