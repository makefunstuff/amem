#!/bin/sh
# Install or verify the pinned encoder under the user's private data directory.
set -eu
umask 077
dest="$HOME/.local/share/amem/model"
base=https://huggingface.co/minishlab/potion-base-8M/resolve/bf8b056651a2c21b8d2565580b8569da283cab23
case "${1-}" in --check|'') ;; *) echo "usage: ./model.sh [--check]" >&2; exit 2 ;; esac
check=${1-}
digest() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'
}
tmp=
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi' EXIT
install_file() {
    if [ -f "$dest/$1" ] && [ "$(digest "$dest/$1")" = "$2" ]; then
        echo "Verified $1"
        return
    fi
    if [ "$check" = --check ]; then echo "Missing or invalid $1" >&2; exit 1; fi
    mkdir -p "$dest"
    tmp=$(mktemp "$dest/.download-XXXXXX")
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 "$base/$1" -o "$tmp"
    if [ "$(digest "$tmp")" != "$2" ]; then echo "Invalid checksum for $1" >&2; exit 1; fi
    mv "$tmp" "$dest/$1"
    tmp=
    echo "Installed $1"
}
install_file model.safetensors f65d0f325faadc1e121c319e2faa41170d3fa07d8c89abd48ca5358d9a223de2
install_file tokenizer.json e67e803f624fb4d67dea1c730d06e1067e1b14d830e2c2202569e3ef0f70bb50
