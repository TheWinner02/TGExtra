#!/bin/bash
set -euo pipefail

install_ldid() {
  local version=2.1.5-procursus8
  local arch sha256 tools_dir download
  arch="$(uname -m)"
  case "$arch" in
    x86_64) sha256=d15baf446b7908b202210f3d852e8ba794c6fba4d7f83fe55f9db89b2a2ff9f6 ;;
    arm64) sha256=99b8c3052c188184e259b9c512f8ceb7c40ca89e44c99bb96b38c4bd635ff4df ;;
    *) echo "Unsupported macOS architecture for ldid: $arch" >&2; return 1 ;;
  esac

  # The upstream macOS binaries depend only on system libraries.
  tools_dir="${RUNNER_TEMP:?RUNNER_TEMP is required}/tgextrafe-build-tools"
  mkdir -p "$tools_dir"
  download="$tools_dir/ldid.download"
  curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/ProcursusTeam/ldid/releases/download/v$version/ldid_macosx_$arch" \
    --output "$download"
  printf '%s  %s\n' "$sha256" "$download" | shasum -a 256 -c -
  chmod 755 "$download"
  mv -f "$download" "$tools_dir/ldid"
  printf '%s\n' "$tools_dir" >> "${GITHUB_PATH:?GITHUB_PATH is required}"
}

if [ "$#" -eq 0 ]; then
  set -- make ldid
fi
for tool in "$@"; do
  case "$tool" in
    make)
      if [ ! -x "$(brew --prefix make)/libexec/gnubin/make" ]; then
        HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_UPGRADE=1 brew install make
      fi
      ;;
    ldid) install_ldid ;;
    *) echo "Unknown build tool: $tool" >&2; exit 1 ;;
  esac
done
