#!/system/bin/sh
# Magisk installer for the SM8850 nftables LKM set (Magisk 20.4+ / KernelSU).

SKIPUNZIP=0

MODID=nftables-sm8850
MODULES=$MODPATH/system/lib/modules
EXPECTED=24

ui_print " "
ui_print "  SM8850 nftables LKM"
ui_print "  ported from NEURAX-FX/ohmylkm nftables-mt6989"
ui_print " "

# ------------------------------------------------------------------- arch
ABI=$(getprop ro.product.cpu.abi)
case "$ABI" in
  arm64*) ;;
  *) abort "! unsupported ABI: $ABI (arm64 required)" ;;
esac

# --------------------------------------------------------------- module set
count=$(find "$MODULES" -maxdepth 1 -name '*.ko' 2>/dev/null | wc -l | tr -d ' ')
ui_print "- modules in package: $count"
[ "$count" -ge "$EXPECTED" ] || abort "! expected at least $EXPECTED .ko files, found $count"

# --------------------------------------------------- vermagic cross-check
running=$(uname -r)
ui_print "- running kernel: $running"
mismatch=0
checked=0
for ko in "$MODULES"/*.ko; do
  [ -f "$ko" ] || continue
  vm=$(tr -c '[:print:]' '\n' < "$ko" 2>/dev/null | grep -m1 '^vermagic=' | cut -d= -f2-)
  [ -n "$vm" ] || continue
  checked=$((checked + 1))
  case "$vm" in
    "$running"*) ;;
    *) mismatch=$((mismatch + 1)); ui_print "  ! $(basename "$ko"): $vm" ;;
  esac
done
ui_print "- vermagic checked: $checked, mismatched: $mismatch"

if [ "$mismatch" -gt 0 ]; then
  ui_print " "
  ui_print "  Modules were built for a different kernel release."
  ui_print "  Rebuild with the device's Module.symvers, or install the"
  ui_print "  matching boot image first. Installation continues; the"
  ui_print "  loader will refuse to insmod mismatched modules."
  ui_print " "
fi

# --------------------------------------------------------- release marker
if [ -f "$MODPATH/release.txt" ]; then
  ui_print "- packaged release: $(cat "$MODPATH/release.txt")"
else
  ui_print "- no release.txt; loader will skip the release gate"
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/customize.sh" 0 0 0755

ui_print " "
ui_print "  Installed. Reboot to load; log: /data/local/tmp/$MODID.log"
ui_print " "
