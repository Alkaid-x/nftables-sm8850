#!/bin/sh
# Package the built modules into a flashable Magisk ZIP.
#
#   KO_DIR         directory holding the .ko files (default: output/abi-port)
#   RELEASE        kernel.release the modules were built for (default: read from
#                  the first module's vermagic)
#   ZIP            output zip path (default: dist/nftables-sm8850-<release>.zip)
#
# usage: scripts/package-magisk.sh
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/.." && pwd)
SRC=$ROOT/magisk/nftables-sm8850
KO_DIR=${KO_DIR:-$ROOT/output/abi-port}

[ -d "$KO_DIR" ] || { echo "KO_DIR not found: $KO_DIR" >&2; exit 2; }
count=$(find "$KO_DIR" -maxdepth 1 -name '*.ko' | wc -l | tr -d ' ')
[ "$count" -gt 0 ] || { echo "no .ko files in $KO_DIR" >&2; exit 2; }

if [ -z "${RELEASE:-}" ]; then
  first=$(find "$KO_DIR" -maxdepth 1 -name '*.ko' | head -1)
  RELEASE=$(tr -c '[:print:]' '\n' < "$first" | grep -m1 '^vermagic=' | cut -d= -f2- | awk '{print $1}')
fi
[ -n "$RELEASE" ] || { echo "cannot determine RELEASE; set it explicitly" >&2; exit 2; }

ZIP=${ZIP:-$ROOT/dist/nftables-sm8850-$RELEASE.zip}
STAGE=$(mktemp -d 2>/dev/null || mktemp -d -t nftsm)
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/META-INF/com/google/android" "$STAGE/system/lib/modules"
cp "$SRC/module.prop"     "$STAGE/"
cp "$SRC/customize.sh"    "$STAGE/"
cp "$SRC/post-fs-data.sh" "$STAGE/"
cp "$SRC/META-INF/com/google/android/update-binary"  "$STAGE/META-INF/com/google/android/"
cp "$SRC/META-INF/com/google/android/updater-script" "$STAGE/META-INF/com/google/android/"
cp "$KO_DIR"/*.ko "$STAGE/system/lib/modules/"
printf '%s\n' "$RELEASE" > "$STAGE/release.txt"

chmod 755 "$STAGE/customize.sh" "$STAGE/post-fs-data.sh" \
          "$STAGE/META-INF/com/google/android/update-binary" 2>/dev/null || true
# Magisk expects update-binary to be the first entry and META-INF early in the zip
mkdir -p "$(dirname "$ZIP")"
rm -f "$ZIP"
( cd "$STAGE" && \
  if command -v zip >/dev/null 2>&1; then
      zip -q -9 -X "$ZIP" META-INF/com/google/android/update-binary
      zip -q -9 -X -r "$ZIP" META-INF module.prop customize.sh post-fs-data.sh release.txt system
  else
      python3 - "$ZIP" <<'PY'
import os, sys, zipfile
zip_path = os.path.abspath(sys.argv[1])
order = ['META-INF/com/google/android/update-binary',
         'META-INF/com/google/android/updater-script']
rest = []
for base, dirs, files in os.walk('.'):
    for name in files:
        rel = os.path.relpath(os.path.join(base, name), '.').replace(os.sep, '/')
        if rel not in order:
            rest.append(rel)
with zipfile.ZipFile(zip_path, 'w', zipfile.ZIP_DEFLATED) as z:
    for rel in order + sorted(rest):
        info = zipfile.ZipInfo(rel, date_time=(1980, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        mode = 0o755 if rel.endswith(('.sh', 'update-binary')) else 0o644
        info.external_attr = (mode & 0xFFFF) << 16
        with open(rel, 'rb') as fh:
            z.writestr(info, fh.read())
PY
  fi
)

echo "packaged $count module(s)"
echo "release  $RELEASE"
echo "zip      $ZIP"
ls -l "$ZIP"
