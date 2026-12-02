#!/bin/bash
# Removes man pages and documentation (docs/rp6-slim.md), except /usr/share/doc/libreswan (owner's choice).
# /usr/share/licenses is not touched. Fails if a file that a program in the image reads from /usr/share/doc at
# run time was present and is gone.
#
# ARMADA_SLIM_ROOT: root to operate on (default /). ARMADA_SLIM_DOC_KEEP: directories under /usr/share/doc
# to keep (tests empty it to check the guard).
set -euo pipefail

root=${ARMADA_SLIM_ROOT:-/}
root=${root%/}
read -r -a keep <<<"${ARMADA_SLIM_DOC_KEEP-libreswan}"

# Files programs in the image read from /usr/share/doc at run time (libreswan's letsencrypt helper).
readers=(/usr/share/doc/libreswan/letsencrypt/oe-letsencrypt-server.conf
         /usr/share/doc/libreswan/letsencrypt/oe-letsencrypt-client.conf)
present=()
for f in "${readers[@]}"; do [ -e "$root$f" ] && present+=("$f"); done

rm -rf -- "$root/usr/share/man"
if [ -d "$root/usr/share/doc" ]; then
    for d in "$root"/usr/share/doc/* "$root"/usr/share/doc/.[!.]*; do
        [ -e "$d" ] || [ -L "$d" ] || continue
        name=${d##*/}
        printf '%s\n' "${keep[@]}" | grep -qxF -- "$name" && continue
        rm -rf -- "$d"
    done
fi

for f in ${present[@]+"${present[@]}"}; do
    [ -e "$root$f" ] || { echo "[rp6-slim] ERROR: the slim pass removed $f, read by /usr/libexec/ipsec/letsencrypt" >&2; exit 1; }
done
