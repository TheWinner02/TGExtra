#!/bin/bash
set -euo pipefail

# Hosted Intel images can retain linked OpenSSL 1.1 tools while ldid pulls in
# OpenSSL 3. Remove only the obsolete keg's prefix links, keeping its files.
brew_prefix="$(brew --prefix)"
if [ -d "$brew_prefix/opt/openssl@1.1" ]; then
  brew unlink openssl@1.1
fi


# Some runner images link these commands through opt/, whereas brew unlink
# only removes the Cellar links it manages. Remove the remaining aliases only
# when their target explicitly belongs to OpenSSL 1.1; preserve other tools.
for command in openssl c_rehash; do
  command_path="$brew_prefix/bin/$command"
  if [ -L "$command_path" ]; then
    target="$(readlink "$command_path")"
    case "$target" in
      "$brew_prefix/opt/openssl@1.1/"* | "$brew_prefix/Cellar/openssl@1.1/"* | ../opt/openssl@1.1/* | ../Cellar/openssl@1.1/*)
        echo "Removing obsolete OpenSSL 1.1 command link: $command_path"
        rm -- "$command_path"
        ;;
    esac
  fi
done

export HOMEBREW_NO_INSTALL_UPGRADE=1
if [ "$#" -eq 0 ]; then
  set -- make ldid
fi
brew install "$@"
