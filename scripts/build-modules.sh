#!/bin/sh
# Build the 24 adapted nftables modules out-of-tree against a patched SM8850 tree.
#
#   KERNEL_TREE    patched kernel source (required)
#   OUT            build output directory      (default: work/build-abi-port)
#   HOST_SYMVERS   Module.symvers from the running device (strongly recommended:
#                  without it every vmlinux CRC is wrong and the modules will not
#                  load on the device)
#   TARGET_RELEASE expected kernel.release      (default: read from HOST_SYMVERS
#                  kernel.release if given, else from the build itself)
#   TOOLCHAIN      directory containing clang/llvm-* (default: PATH)
#   JOBS           parallel make jobs           (default: 8)
#
# usage: scripts/build-modules.sh
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/.." && pwd)

TREE=${KERNEL_TREE:-}
[ -n "$TREE" ] || { echo "KERNEL_TREE is required" >&2; exit 2; }
[ -f "$TREE/include/net/netns/flow_table.h" ] || {
    echo "$TREE is not patched; run scripts/apply-patches.sh first" >&2; exit 2; }

OUT=${OUT:-$ROOT/work/build-abi-port}
FRAGMENT=${FRAGMENT:-$ROOT/configs/nftables.fragment}
DEST=${DEST:-$ROOT/output/abi-port}
JOBS=${JOBS:-8}

if [ -n "${TOOLCHAIN:-}" ]; then
    PATH="$TOOLCHAIN:$PATH"
    export PATH
fi

MAKE="make -C $TREE O=$OUT ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION= -j$JOBS"

mkdir -p "$OUT" "$DEST" "$ROOT/reports/logs"

# ---------------------------------------------------------------- 1. config
if [ ! -f "$OUT/.config" ]; then
    echo "== gki_defconfig"
    $MAKE gki_defconfig > "$ROOT/reports/logs/config-base.log" 2>&1
fi

echo "== merge nftables fragment"
cp "$OUT/.config" "$OUT/.config.orig"
sh "$TREE/scripts/config" --file "$OUT/.config" \
    --set-str LOCALVERSION "-Brokestar" \
    --disable LOCALVERSION_AUTO
while IFS= read -r line; do
    case "$line" in
        ''|'#'*) continue ;;
    esac
    case "$line" in
        '# CONFIG_'*' is not set')
            key=$(printf '%s' "$line" | sed 's/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1/')
            sh "$TREE/scripts/config" --file "$OUT/.config" --disable "${key#CONFIG_}"
            ;;
        CONFIG_*=m)  sh "$TREE/scripts/config" --file "$OUT/.config" --module  "${line%%=*}" ;;
        CONFIG_*=y)  sh "$TREE/scripts/config" --file "$OUT/.config" --enable  "${line%%=*}" ;;
        CONFIG_*=*)  sh "$TREE/scripts/config" --file "$OUT/.config" --set-str \
                        "${line%%=*}" "$(printf '%s' "${line#*=}" | sed 's/^"//; s/"$//')" ;;
    esac
done < "$FRAGMENT"

echo "== olddefconfig"
$MAKE olddefconfig > "$ROOT/reports/logs/olddefconfig.log" 2>&1

for key in CONFIG_MODVERSIONS CONFIG_CFI_CLANG CONFIG_DEBUG_INFO_BTF \
           CONFIG_NF_TABLES CONFIG_NF_FLOW_TABLE CONFIG_NF_CONNTRACK_BRIDGE; do
    want=y
    [ "$key" = CONFIG_NF_TABLES ] && want=m
    [ "$key" = CONFIG_NF_FLOW_TABLE ] && want=m
    [ "$key" = CONFIG_NF_CONNTRACK_BRIDGE ] && want=m
    got=$(grep -E "^$key=" "$OUT/.config" | head -1 | cut -d= -f2)
    [ "$got" = "$want" ] || { echo "config $key is '$got', expected '$want'" >&2; exit 1; }
done
grep -q '^# CONFIG_NF_FLOW_TABLE_PROCFS is not set' "$OUT/.config" || {
    echo "CONFIG_NF_FLOW_TABLE_PROCFS must stay off" >&2; exit 1; }
grep -q '^# CONFIG_BRIDGE_NETFILTER is not set' "$OUT/.config" || {
    echo "CONFIG_BRIDGE_NETFILTER must stay off (host ABI)" >&2; exit 1; }

# ------------------------------------------------------- 2. modules_prepare
echo "== modules_prepare"
$MAKE modules_prepare > "$ROOT/reports/logs/modules_prepare.log" 2>&1

# --------------------------------------------------- 3. host symbol table
if [ -n "${HOST_SYMVERS:-}" ]; then
    [ -f "$HOST_SYMVERS" ] || { echo "HOST_SYMVERS not found: $HOST_SYMVERS" >&2; exit 2; }
    cp "$HOST_SYMVERS" "$OUT/Module.symvers"
    echo "== using device Module.symvers ($HOST_SYMVERS)"
else
    echo "WARNING: HOST_SYMVERS not set; vmlinux CRCs will not match the device" >&2
fi

RELEASE=$(cat "$OUT/include/config/kernel.release")
if [ -n "${TARGET_RELEASE:-}" ] && [ "$RELEASE" != "$TARGET_RELEASE" ]; then
    echo "kernel.release mismatch: built '$RELEASE', device '$TARGET_RELEASE'" >&2
    exit 1
fi
echo "kernel.release = $RELEASE"

# ------------------------------------------------------------- 4. build set
MODULES="nf_tables nft_ct nft_nat nft_chain_nat nft_masq nft_limit nft_redir nft_log \
nft_fib nft_reject nft_fib_ipv4 nft_reject_ipv4 nft_fib_ipv6 nft_reject_ipv6 \
nft_fib_inet nft_reject_inet nf_flow_table nf_flow_table_inet nft_flow_offload \
nf_conntrack_bridge nft_meta_bridge nft_reject_bridge nft_tproxy nft_socket"

dir_of() {
    case "$1" in
        nft_fib_ipv4|nft_reject_ipv4) echo net/ipv4/netfilter ;;
        nft_fib_ipv6|nft_reject_ipv6) echo net/ipv6/netfilter ;;
        nf_conntrack_bridge|nft_meta_bridge|nft_reject_bridge) echo net/bridge/netfilter ;;
        *) echo net/netfilter ;;
    esac
}

EXPORTS="$ROOT/reports/abi-port-built-module-exports.symvers"
: > "$EXPORTS"
rm -f "$DEST"/*.ko "$DEST"/modules.dep
printf '[]\n' > "$ROOT/reports/abi-port-build-results.json"

failed=0
results=""
for m in $MODULES; do
    d=$(dir_of "$m")
    extra=""
    [ "$m" = nf_tables ] || extra="KBUILD_EXTRA_SYMBOLS=$EXPORTS"
    echo "== $m.ko  ($d)"
    # shellcheck disable=SC2086
    if $MAKE "M=$TREE/$d" "$m.ko" $extra > "$ROOT/reports/logs/build-$m.log" 2>&1; then
        cp "$TREE/$d/$m.ko" "$DEST/$m.ko"
        # record this module's own exports for the next modules
        if [ -f "$TREE/$d/Module.symvers" ]; then
            awk -F'\t' -v n="$m" '{ split($3, p, "/"); if (p[length(p)] == n ".ko") print }' \
                "$TREE/$d/Module.symvers" >> "$EXPORTS" || true
        fi
        results="$results{\"module\":\"$m.ko\",\"exit_code\":0,\"source_directory\":\"$d\"},"
    else
        echo "FAILED: $m.ko (see reports/logs/build-$m.log)" >&2
        results="$results{\"module\":\"$m.ko\",\"exit_code\":1,\"source_directory\":\"$d\"},"
        failed=1
        [ "$m" = nf_tables ] && { echo "core module failed; aborting" >&2; break; }
    fi
done

printf '[%s]\n' "${results%,}" > "$ROOT/reports/abi-port-build-results.json"

# ------------------------------------------------------ 5. modules.dep
: > "$DEST/modules.dep"
for m in $MODULES; do
    [ -f "$DEST/$m.ko" ] || continue
    dep=$(modinfo -F depends "$DEST/$m.ko" 2>/dev/null | tr ',' ' ' || true)
    line="$m:"
    for p in $dep; do
        [ -n "$p" ] || continue
        [ -f "$DEST/$p.ko" ] || { echo "$m.ko depends on $p.ko which was not built" >&2; failed=1; }
        line="$line $p.ko"
    done
    printf '%s\n' "$line" >> "$DEST/modules.dep"
done

count=$(find "$DEST" -maxdepth 1 -name '*.ko' | wc -l | tr -d ' ')
echo "built $count module(s) into $DEST"
exit $failed
