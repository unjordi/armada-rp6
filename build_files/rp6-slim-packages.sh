#!/bin/bash
# Removes the desktop apps the RP6 image does not ship (docs/rp6-slim.md), and fails the build when one of them
# has a dependent left in the image or when dnf takes anything else with it.
#
# ARMADA_SLIM_PACKAGES: removal list, dependents before what they depend on (tests change the order).
set -euo pipefail

# krunner-bazaar searches Bazaar's catalogue; WebKitGTK 6.0 and its JavaScriptCore are only used by Bazaar.
read -r -a packages <<<"${ARMADA_SLIM_PACKAGES:-heroic-games-launcher firefox krunner-bazaar bazaar webkitgtk6.0 javascriptcoregtk6.0}"

before=$(mktemp); after=$(mktemp)
trap 'rm -f "$before" "$after"' EXIT
rpm -qa --qf '%{NAME}\n' | sort -u > "$before"

for pkg in "${packages[@]}"; do
    rpm -q "$pkg" >/dev/null 2>&1 || continue
    if ! blockers=$(rpm -e --test "$pkg" 2>&1); then
        echo "[rp6-slim] ERROR: cannot remove $pkg, other packages need it:" >&2
        printf '%s\n' "$blockers" | sed 's/^/    /' >&2
        exit 1
    fi
    dnf5 -y remove --no-autoremove "$pkg"
done

rpm -qa --qf '%{NAME}\n' | sort -u > "$after"
extra=$(comm -23 "$before" "$after" | grep -vxF -f <(printf '%s\n' "${packages[@]}") || true)
if [ -n "$extra" ]; then
    echo "[rp6-slim] ERROR: removing the slim packages also removed: $extra" >&2
    exit 1
fi
if unsatisfied=$(rpm -Va --nofiles --noscripts 2>&1 | grep -i 'unsatisfied'); then
    echo "[rp6-slim] ERROR: the slim pass left unsatisfied dependencies:" >&2
    printf '%s\n' "$unsatisfied" >&2
    exit 1
fi
