#!/bin/bash
# SPDX-License-Identifier: PostgreSQL
# SPDX-FileCopyrightText: © 2026 m-creations GmbH
# Compares the parts of the PostgreSQL sources that binary_jsonb mirrors
# with the copies in upstream/snapshot/. The validation in
# src/binary_jsonb.c follows the storage format of jsonb and numeric as
# these parts define it; a change there is a reason to read the
# validation again.
#
# Usage: script/check-upstream.sh [--update] [REF]
#   REF       branch, tag or commit of PostgreSQL (default: master)
#   --update  take the present state as the new snapshot
# Environment:
#   PG_SOURCE  a checkout of PostgreSQL to read instead of fetching
#   PG_RAW     base address of the raw files
#              (default: https://raw.githubusercontent.com/postgres/postgres)
# Exit status: 0 unchanged, 1 changed, 2 a part could not be read.
set -uo pipefail
cd "$(dirname "$0")/.."

update=0
[ "${1:-}" = "--update" ] && { update=1; shift; }
ref=${1:-master}
raw=${PG_RAW:-https://raw.githubusercontent.com/postgres/postgres}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

if [ -z "${PG_SOURCE:-}" ]; then
    commit=$(git ls-remote https://github.com/postgres/postgres "$ref" | head -1 | cut -f1)
    commit=${commit:-$ref}
else
    commit=$(git -C "$PG_SOURCE" rev-parse HEAD)
fi

source_file() {  # path: prints the name of a local copy
    local path=$1 copy="$work/$(echo "$1" | tr / _)"
    if [ ! -s "$copy" ]; then
        if [ -n "${PG_SOURCE:-}" ]; then
            cp "$PG_SOURCE/$path" "$copy" || return 1
        else
            curl -fsSL --retry 3 -o "$copy" "$raw/$commit/$path" || return 1
        fi
    fi
    echo "$copy"
}

extract() {  # file kind start end
    if [ "$2" = function ]; then
        # the line with the return type, then the definition up to its closing brace
        awk -v name="$3" '
            !on && index($0, name "(") == 1 { on = 1; print prev }
            on { print }
            on && $0 == "}" { exit }
            { prev = $0 }' "$1"
    else
        awk -v start="$3" -v end="$4" '
            !on && $0 ~ start { on = 1 }
            on { print }
            on && $0 ~ end { exit }' "$1"
    fi
}

status=0
while IFS=$'\t' read -r name path kind start end; do
    [ -n "$name" ] || continue
    file=$(source_file "$path") || { echo "cannot read $path at $commit" >&2; status=2; continue; }
    extract "$file" "$kind" "$start" "$end" > "$work/$name.now"
    if [ ! -s "$work/$name.now" ]; then
        echo "$name: not found in $path any more" >&2
        [ $status -lt 2 ] && status=2
        continue
    fi
    if [ $update = 1 ]; then
        cp "$work/$name.now" "upstream/snapshot/$name.c"
    elif ! diff -u --label "snapshot/$name ($(cat upstream/COMMIT))" --label "$path ($commit)" \
              "upstream/snapshot/$name.c" "$work/$name.now"; then
        [ $status -lt 1 ] && status=1
    fi
done < upstream/regions.tsv

if [ $update = 1 ] && [ $status = 0 ]; then
    echo "$commit" > upstream/COMMIT
    echo "snapshot taken at $commit"
elif [ $status = 0 ]; then
    echo "unchanged between $(cat upstream/COMMIT) and $commit"
fi
exit $status
