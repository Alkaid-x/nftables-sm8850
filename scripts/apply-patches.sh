#!/bin/sh
# Apply the three SM8850 ABI-adaptation patches to a kernel source tree.
#
# usage: scripts/apply-patches.sh <kernel-tree> [--check]
#
# The tree must be a clean checkout of Alkaid-x/android_kernel_common_sm8850 @ v1
# (Makefile: VERSION=6 PATCHLEVEL=12 SUBLEVEL=23).
#
# The patches are cumulative: 0003's include/net/net_namespace.h hunk expects the
# state left behind by 0001. So --check cannot simply dry-run each patch against
# the pristine tree; it copies the tree to a scratch directory and really applies
# all three there, leaving <kernel-tree> untouched. Any fuzz, offset or reject
# makes --check fail.
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PATCHDIR="$HERE/../patches"

TREE=${1:-}
[ -n "$TREE" ] || { echo "usage: $0 <kernel-tree> [--check]" >&2; exit 2; }
[ -f "$TREE/Makefile" ] || { echo "not a kernel tree: $TREE" >&2; exit 2; }
[ -f "$TREE/include/net/netns/nftables.h" ] || {
    echo "tree is already patched or is not the SM8850 baseline: $TREE" >&2; exit 2; }

MODE=apply
if [ "${2:-}" = "--check" ]; then
    MODE=check
fi

PATCHES="0001-preserve-struct-net-move-gencursor-to-pernet.patch
0002-nft-chain-nat-inet-family-ops-adapter.patch
0003-flowtable-private-pernet-host-abi.patch"

for name in $PATCHES; do
    [ -f "$PATCHDIR/$name" ] || { echo "missing patch: $PATCHDIR/$name" >&2; exit 2; }
done

if [ "$MODE" = check ]; then
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT INT TERM
    # patch matches on context, not absolute line numbers, so copying just the
    # files the patches touch is a faithful check and avoids duplicating a
    # multi-gigabyte kernel tree. Build the union list first: several patches
    # touch the same file, and each must be copied exactly once so the
    # cumulative application is not reset by a later patch's file list.
    : > "$WORK/files"
    for name in $PATCHES; do
        grep '^+++ b/' "$PATCHDIR/$name" | sed 's|^+++ b/||' >> "$WORK/files"
    done
    sort -u "$WORK/files" > "$WORK/files.uniq"
    while IFS= read -r rel; do
        if [ ! -f "$TREE/$rel" ]; then
            echo "baseline is missing $rel" >&2
            exit 1
        fi
        mkdir -p "$WORK/$(dirname "$rel")"
        cp "$TREE/$rel" "$WORK/$rel"
    done < "$WORK/files.uniq"
    echo "check: $(wc -l < "$WORK/files.uniq" | tr -d ' ') file(s) to patch"
    for name in $PATCHES; do
        echo "check $name"
        patch -p1 -d "$WORK" --forward --no-backup-if-mismatch -f -i "$PATCHDIR/$name"
    done
    if [ -n "$(find "$WORK" -name '*.rej' -print -quit)" ]; then
        echo "check failed: rejects present" >&2
        find "$WORK" -name '*.rej' >&2
        exit 1
    fi
    echo "done: check (all patches apply cleanly)"
    exit 0
fi

for name in $PATCHES; do
    echo "apply $name"
    patch -p1 -d "$TREE" --forward --no-backup-if-mismatch -i "$PATCHDIR/$name"
done

echo "done: apply"
