#!/system/bin/sh
# post-fs-data loader for the SM8850 nftables LKM set.
# Never blocks boot: every failure path ends in exit 0.

MODDIR=${0%/*}
MODID=nftables-sm8850
LOG=/data/local/tmp/$MODID.log
MARK=/data/adb/$MODID/.loaded
MODULES=$MODDIR/system/lib/modules
RELEASE_FILE=$MODDIR/release.txt

mkdir -p /data/adb/$MODID 2>/dev/null

log() { echo "[$(date '+%H:%M:%S')] $*" >> "$LOG" 2>/dev/null; }

# ---------------------------------------------------------------- idempotent
boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if [ -f "$MARK" ] && [ "$(cat "$MARK" 2>/dev/null)" = "$boot_id" ]; then
  log "already loaded this boot"
  exit 0
fi

: > "$LOG"
log "post-fs-data start, running release: $(uname -r)"

# ------------------------------------------------------------- sanity checks
if [ "$(getprop sys.kernel.modules.disabled 2>/dev/null)" = "1" ]; then
  log "ERROR: modules_disabled=1, cannot load"
  exit 0
fi
if [ ! -d "$MODULES" ]; then
  log "ERROR: module directory missing: $MODULES"
  exit 0
fi
if [ -f "$RELEASE_FILE" ]; then
  want=$(cat "$RELEASE_FILE" 2>/dev/null)
  have=$(uname -r)
  if [ -n "$want" ] && [ "$want" != "$have" ]; then
    log "ERROR: built for '$want' but running '$have'; nothing loaded"
    exit 0
  fi
fi

# --------------------------------------------------------------- load order
ORDER="nf_tables nft_ct nft_nat nft_chain_nat nft_masq nft_limit nft_redir nft_log
nft_fib nft_reject nft_fib_ipv4 nft_reject_ipv4 nft_fib_ipv6 nft_reject_ipv6
nft_fib_inet nft_reject_inet nf_flow_table nf_flow_table_inet nft_flow_offload
nf_conntrack_bridge nft_meta_bridge nft_reject_bridge nft_tproxy nft_socket"

fail=0
for m in $ORDER; do
  ko="$MODULES/$m.ko"
  if [ ! -f "$ko" ]; then
    log "MISSING $m.ko"
    fail=1
    continue
  fi
  if [ -d "/sys/module/$m" ]; then
    log "SKIP $m (already present)"
    continue
  fi
  if insmod "$ko" 2>>"$LOG"; then
    log "OK   $m"
  else
    log "FAIL $m (insmod error above)"
    fail=1
  fi
done

if [ "$fail" = 0 ]; then
  echo "$boot_id" > "$MARK" 2>/dev/null
  log "all modules loaded"
else
  log "one or more modules failed; check dmesg and $LOG"
fi

exit 0
