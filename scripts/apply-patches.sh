#!/bin/sh
# Apply the three SM8850 ABI-adaptation patches to a kernel source tree.
#
# usage: scripts/apply-patches.sh <kernel-tree> [--check]
#
# The tree must be a clean checkout of Alkaid-x/android_kernel_common_sm8850 @ v1
# (Makefile: VERSION=6 PATCHLEVEL=12 SUBLEVEL=23). Patches are applied in order;
# the resulting files are byte-identical to what this repository verifies.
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

for name in \
    0001-preserve-struct-net-move-gencursor-to-pernet.patch \
    0002-nft-chain-nat-inet-family-ops-adapter.patch \
    0003-flowtable-private-pernet-host-abi.patch
do
    file="$PATCHDIR/$name"
    [ -f "$file" ] || { echo "missing patch: $file" >&2; exit 2; }
    if [ "$MODE" = check ]; then
        echo "check $name"
        patch -p1 -d "$TREE" --dry-run --forward --no-backup-if-mismatch -i "$file"
    else
        echo "apply $name"
        patch -p1 -d "$TREE" --forward --no-backup-if-mismatch -i "$file"
    fi
done

echo "done: $MODE"
