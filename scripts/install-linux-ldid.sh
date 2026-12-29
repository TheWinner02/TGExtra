#!/bin/bash
set -euo pipefail

dest="${1:?Pass the destination for ldid}"
digest=d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9
if [ -x "$dest" ] && printf '%s  %s\n' "$digest" "$dest" | sha256sum --status -c; then
    exit 0
fi
curl -fsSL --retry 3 https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus8/ldid_linux_x86_64 -o "$dest.part"
printf '%s  %s\n' "$digest" "$dest.part" | sha256sum -c
chmod 755 "$dest.part"
mv -f "$dest.part" "$dest"
