#!/bin/sh
# Manual loader for the built module set (run as root on the device).
#
#   --dry-run   print what would be loaded and exit
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# Default to the modules shipped inside a flashed module, else fall back to the
# build output of a local run. The old line reassigned $MODULES from itself, so
# the fallback never happened.
if [ -z "${MODULES:-}" ]; then
    if [ -d "$HERE/system/lib/modules" ]; then
        MODULES=$HERE/system/lib/modules
    else
        MODULES=$HERE/../output/abi-port
    fi
fi
if [ ! -d "$MODULES" ]; then
    echo "module directory not found: $MODULES" >&2
    exit 1
fi

ORDER="nf_tables nft_ct nft_nat nft_chain_nat nft_masq nft_limit nft_redir nft_log
nft_fib nft_reject nft_fib_ipv4 nft_reject_ipv4 nft_fib_ipv6 nft_reject_ipv6
nft_fib_inet nft_reject_inet nf_flow_table nf_flow_table_inet nft_flow_offload
nf_conntrack_bridge nft_meta_bridge nft_reject_bridge nft_tproxy nft_socket"

dry=0
[ "${1:-}" = "--dry-run" ] && dry=1

if [ "$dry" = 0 ] && [ "$(id -u)" != 0 ]; then
  echo "run as root, or use --dry-run" >&2
  exit 1
fi

release=$(uname -r 2>/dev/null || echo unknown)
echo "kernel release: $release"
echo "module dir:     $MODULES"
built=$(find "$MODULES" -maxdepth 1 -name '*.ko' | head -1)
if [ -n "$built" ]; then
    vm=$(tr -c '[:print:]' '\n' < "$built" | grep -m1 '^vermagic=' | cut -d= -f2- | awk '{print $1}' || true)
    if [ -n "$vm" ] && [ "$vm" != "$release" ]; then
        echo
        echo "refusing to load: modules were built for '$vm' but this kernel" >&2
        echo "is '$release'. Rebuild against the device's Module.symvers." >&2
        exit 1
    fi
fi
echo "load order:     $ORDER"
echo

missing=0
for m in $ORDER; do
  if [ -f "$MODULES/$m.ko" ]; then
    vm=$(tr -c '[:print:]' '\n' < "$MODULES/$m.ko" | grep -m1 '^vermagic=' | cut -d= -f2- || true)
    echo "  present  $m.ko   ($vm)"
  else
    echo "  MISSING  $m.ko"
    missing=1
  fi
done
[ "$missing" = 0 ] || { echo; echo "module set incomplete" >&2; exit 1; }

if [ "$dry" = 1 ]; then
  echo
  echo "dry run: nothing loaded"
  exit 0
fi

printf 'Type y to continue: '
read -r answer
[ "$answer" = y ] || { echo "aborted"; exit 1; }

fail=0
for m in $ORDER; do
  if [ -d "/sys/module/$m" ]; then
    echo "SKIP $m (already loaded)"
    continue
  fi
  if insmod "$MODULES/$m.ko"; then
    echo "OK   $m"
  else
    echo "FAIL $m" >&2
    fail=1
  fi
done

[ "$fail" = 0 ] && echo "all modules loaded" || { echo "some modules failed; check dmesg" >&2; exit 1; }
