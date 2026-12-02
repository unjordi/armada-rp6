#!/bin/bash
# rp6-slim-packages.sh and rp6-slim-docs.sh run inside the real image (rpm database, dnf, files):
#   A. the slim apps are gone, nothing else was removed, no dependency is left unsatisfied, man pages and
#      /usr/share/doc are gone except libreswan's (all its files kept), licenses untouched;
#   B. a removal order that leaves a dependent (WebKitGTK before Bazaar) fails and removes nothing;
#   C. a /usr/share/doc file read at run time (libreswan letsencrypt config, created here: the image does not
#      ship it) removed by the pass fails the build.
# Needs podman able to run the image (qemu-user on a non-arm64 host) and ARMADA_SLIM_TEST_IMAGE, e.g.
# ghcr.io/unjordi/armada-rp6:develop. Without them it prints SKIP and exits 0.
set -uo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
img=${ARMADA_SLIM_TEST_IMAGE:-}
if [ -z "$img" ] || ! command -v podman >/dev/null 2>&1; then
    echo "SKIP rp6-slim-image-test: set ARMADA_SLIM_TEST_IMAGE and install podman"
    exit 0
fi
fail=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
run() { podman run --rm --arch arm64 -v "$repo/build_files:/b:ro,Z" "$img" bash -c "$1" 2>&1; }

out=$(run '
    rpm -qa --qf "%{NAME}\n" | sort -u > /tmp/before
    du -sb /usr | cut -f1 > /tmp/size0
    find /usr/share/doc/libreswan -type f | wc -l > /tmp/lsw0
    bash /b/rp6-slim-packages.sh >/tmp/pkg.log 2>&1; echo "pkg_rc=$?"
    bash /b/rp6-slim-docs.sh >/tmp/doc.log 2>&1; echo "doc_rc=$?"
    rpm -qa --qf "%{NAME}\n" | sort -u > /tmp/after
    echo "removed=$(comm -23 /tmp/before /tmp/after | tr "\n" " ")"
    for p in heroic-games-launcher firefox krunner-bazaar bazaar webkitgtk6.0 javascriptcoregtk6.0; do rpm -q $p >/dev/null 2>&1 && echo "still=$p"; done
    echo "unsatisfied=$(rpm -Va --nofiles --noscripts 2>&1 | grep -ci unsatisfied)"
    echo "man=$( [ -e /usr/share/man ] && echo present || echo absent)"
    echo "doc=$(ls -A /usr/share/doc | tr "\n" " ")"
    echo "libreswan_files=$(find /usr/share/doc/libreswan -type f | wc -l)/$(cat /tmp/lsw0)"
    echo "licenses=$(ls /usr/share/licenses | wc -l)"
    echo "freed_mb=$(( ($(cat /tmp/size0) - $(du -sb /usr | cut -f1)) / 1048576 ))"
    tail -n 3 /tmp/pkg.log /tmp/doc.log
')
printf '%s\n' "$out" | sed 's/^/     /'
val() { sed -n "s/^$1=//p" <<<"$out" | head -1; }
check "A package pass succeeds" "$([ "$(val pkg_rc)" = 0 ] && echo 0 || echo 1)"
check "A doc pass succeeds" "$([ "$(val doc_rc)" = 0 ] && echo 0 || echo 1)"
check "A no slim app left installed" "$(grep -q '^still=' <<<"$out" && echo 1 || echo 0)"
check "A exactly the slim apps removed" \
    "$([ "$(val removed | tr ' ' '\n' | sed '/^$/d' | sort | tr '\n' ' ')" = "bazaar firefox heroic-games-launcher javascriptcoregtk6.0 krunner-bazaar webkitgtk6.0 " ] && echo 0 || echo 1)"
check "A no unsatisfied dependency (rpm -Va)" "$([ "$(val unsatisfied)" = 0 ] && echo 0 || echo 1)"
check "A man pages removed" "$([ "$(val man)" = absent ] && echo 0 || echo 1)"
check "A /usr/share/doc holds only libreswan" "$([ "$(val doc)" = "libreswan " ] && echo 0 || echo 1)"
check "A every libreswan doc file kept" "$(v=$(val libreswan_files); [ "${v%/*}" = "${v#*/}" ] && [ "${v%/*}" -gt 0 ] && echo 0 || echo 1)"
check "A /usr/share/licenses untouched" "$([ "$(val licenses)" -gt 0 ] 2>/dev/null && echo 0 || echo 1)"

out=$(run 'ARMADA_SLIM_PACKAGES="webkitgtk6.0 bazaar" bash /b/rp6-slim-packages.sh 2>&1 | tail -4; echo "rc=${PIPESTATUS[0]}"; rpm -q webkitgtk6.0 bazaar >/dev/null && echo kept=yes')
printf '%s\n' "$out" | sed 's/^/     /'
check "B dependent left: package pass fails naming bazaar" \
    "$([ "$(val rc)" != 0 ] && grep -q 'cannot remove webkitgtk6.0' <<<"$out" && grep -q bazaar <<<"$out" && echo 0 || echo 1)"
check "B nothing removed" "$([ "$(val kept)" = yes ] && echo 0 || echo 1)"

out=$(run 'mkdir -p /usr/share/doc/libreswan/letsencrypt && touch /usr/share/doc/libreswan/letsencrypt/oe-letsencrypt-server.conf
    ARMADA_SLIM_DOC_KEEP="" bash /b/rp6-slim-docs.sh 2>&1 | tail -n 2; echo "rc=${PIPESTATUS[0]}"')
printf '%s\n' "$out" | sed 's/^/     /'
check "C libreswan doc not kept: doc pass fails naming letsencrypt" \
    "$([ "$(val rc)" != 0 ] && grep -q 'read by /usr/libexec/ipsec/letsencrypt' <<<"$out" && echo 0 || echo 1)"

exit "$fail"
