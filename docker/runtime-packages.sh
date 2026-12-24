#!/usr/bin/env bash
# Resolve the system libraries of locally built binaries on this Debian suite
# and architecture. Ignore libraries shipped by the build itself.
set -euo pipefail

libraries="$(ldd "$@")"
if grep -q 'not found' <<< "$libraries"; then
    echo "$libraries" >&2
    exit 1
fi

# Match both sides of usrmerge. Package-owner records end in a colon,
# unlike the human-readable diversion records from dpkg-query.
awk '/=>/ && $3 ~ /^\/(usr\/)?lib\// {
    sub(/^\/(usr\/)?/, "", $3); print "*" $3
}' <<< "$libraries" \
    | sort -u \
    | xargs -r dpkg-query --search \
    | awk 'sub(/:$/, "", $1) { print $1 }' \
    | sort -u
