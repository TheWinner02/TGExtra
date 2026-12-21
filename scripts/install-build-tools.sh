#!/bin/bash
set -euo pipefail

# Hosted Intel images can retain linked OpenSSL 1.1 tools while ldid pulls in
# OpenSSL 3. Remove only the obsolete keg's prefix links, keeping its files.
brew_prefix="$(brew --prefix)"
if [ -d "$brew_prefix/opt/openssl@1.1" ]; then
  brew unlink openssl@1.1
fi

export HOMEBREW_NO_INSTALL_UPGRADE=1
if [ "$#" -eq 0 ]; then
  set -- make ldid
fi
brew install "$@"
