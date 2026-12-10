# nftables-sm8850

Magisk module that loads a 24-module nftables set on SM8850 (Android 16, GKI 6.12.23),
ported from [`NEURAX-FX/ohmylkm` → `nftables-mt6989`](https://github.com/NEURAX-FX/ohmylkm/tree/main/nftables-mt6989).

The upstream tree targets `6.1.115-android14-oki-xiaoxiaow` on MT6989. This port targets
[`Alkaid-x/android_kernel_common_sm8850` @ `v1`](https://github.com/Alkaid-x/android_kernel_common_sm8850/tree/v1)
(`Makefile`: `VERSION=6 PATCHLEVEL=12 SUBLEVEL=23`, `LOCALVERSION=-Brokestar`).

## What it gives you

| Module | Module | Module |
| --- | --- | --- |
| `nf_tables` | `nft_fib_ipv4` | `nf_flow_table_inet` |
| `nft_ct` | `nft_reject_ipv4` | `nft_flow_offload` |
| `nft_nat` | `nft_fib_ipv6` | `nf_conntrack_bridge` |
| `nft_chain_nat` | `nft_reject_ipv6` | `nft_meta_bridge` |
| `nft_masq` | `nft_fib_inet` | `nft_reject_bridge` |
| `nft_limit` | `nft_reject_inet` | `nft_tproxy` |
| `nft_redir` | `nft_fib` | `nft_socket` |
| `nft_log` | `nft_reject` | |

Software flow offload only. No hardware offload, and nothing in this module touches your
existing firewall rules — it only makes the modules loadable.

## Why three patches are needed

The SM8850 host kernel builds netfilter in-tree and freezes the layout of `struct net`
and friends through `ANDROID_KABI_RESERVE`. An out-of-tree module that carries its own
copy of `netns_nftables`, `netns_ft`, `nf_tcp_net` or `nf_udp_net` would write past the
host's fields at load time, so everything the modules own has to move into module-private
pernet storage.

| Patch | Host field removed from ABI | Replacement |
| --- | --- | --- |
| `0001` | `struct netns_nftables nft` in `struct net` | `gencursor` moves into `struct nftables_pernet`, read via `nft_pernet()` |
| `0002` | — | inet NAT chain registers IPv4/IPv6 ops directly through the exported per-family helpers; `chain_alloc_size` allocates room for both |
| `0003` | `struct netns_ft ft`, `nf_tcp_net.offload_timeout`, `nf_udp_net.offload_timeout` | module-private `pernet_operations` with its own id/size, `nf_flow_table_pernet()`; the two `nf_flowtable_*_timeout` sysctls are dropped |

On 6.12.23 `base_seq` already lives in `struct nftables_pernet`, so `0001` only moves
`gencursor` — upstream's MT6989 patch had to move both.

After `0003` there is no `net->nft.`, `net->ft`, `tn->offload_timeout`, `un->offload_timeout`
or `NF_SYSCTL_CT_PROTO_TIMEOUT_*_OFFLOAD` left anywhere in the tree. The netfilter
`Makefile` needs no change: `nf_flow_table-objs` is already the 6.12 list, and the
`nf_flow_table_bpf.o` guard matches the `static inline` stub in `nf_flow_table.h` when
`CONFIG_DEBUG_INFO_BTF_MODULES=n`.

### Patch application is verified byte-for-byte

`scripts/apply-patches.sh` applied to a pristine `v1` checkout produces output that is
identical to the tree this repository was validated against: 16 patched source files,
zero `.rej`/`.orig`, and zero residual references to the removed host fields.

## Repository layout

```
configs/nftables.fragment        Kconfig fragment merged on top of gki_defconfig
inputs/manifest.json             kernel pin, module order, required ABI config
inputs/host-packages.json        upstream Fedora host package list (reference only)
patches/0001-*.patch             move gencursor into nftables_pernet
patches/0002-*.patch             inet NAT family ops adapter
patches/0003-*.patch             flowtable + offload timeouts to private pernet
patches/manifest.json            patch order, sha256, rationale
scripts/apply-patches.sh         apply (or --check) the three patches to a tree
scripts/build-modules.sh         configure + build all 24 modules out-of-tree
scripts/package-magisk.sh        package output/abi-port into a flashable ZIP
scripts/layout-probe.c           upstream struct-layout probe (reference)
magisk/nftables-sm8850/          module.prop, customize.sh, post-fs-data.sh, META-INF
load.sh                          manual loader for on-device testing
tests/                           upstream contract/verify tests (MT6989, reference)
.github/workflows/build.yml      CI: patch, build, package, upload the ZIP
```

## Build

### CI

Push to `main` or run the `build` workflow by hand. It installs the host packages and the
distribution `clang-18` / `lld-18` / `llvm-18` (symlinked into `/opt/llvm-bin`, because
Kbuild with `LLVM=1` looks for unsuffixed tool names), clones the pinned kernel commit,
applies the patches, builds all 24 modules, packages the ZIP, and uploads it as the
`nftables-sm8850-magisk` artifact. `reports/logs/` and the final `.config` go up as
`nftables-sm8850-logs` on every run, including failures.
Set the `target_release` input to your device's `uname -r` to add the release gate.

Host packages the tree needs beyond the usual kernel set: `libdw-dev` (plus `zlib1g-dev`)
for `scripts/gendwarfksyms`, which the tree builds as a host program and whose
`gendwarfksyms.h` includes `<dwarf.h>` and `<elfutils/libdw.h>`; and `pkg-config`, which
`scripts/Makefile` uses to resolve `sign-file`'s libraries.

### Locally

Prerequisites: a Linux host (or WSL), the SM8850 kernel tree checked out at `v1`, an
Android LLVM toolchain, and `bc`, `bison`, `flex`, `libelf`, `pahole`, `openssl`, `kmod`.

```sh
git clone -b v1 https://github.com/Alkaid-x/android_kernel_common_sm8850.git kernel
cd kernel && git checkout c2c864a53ba7d0577267c4a69590bd9a540ced58 && cd ..

# 1. apply the ABI patches
sh nftables-sm8850/scripts/apply-patches.sh kernel

# 2. pull the device's symbol table (this is what makes the modules loadable)
adb shell "su -c 'cat /proc/config.gz'" > inputs/target.config.gz
# Module.symvers comes from the kernel build that produced your boot image

# 3. build
KERNEL_TREE=$PWD/kernel \
TOOLCHAIN=/opt/android-llvm/bin \
HOST_SYMVERS=$PWD/inputs/Module.symvers \
TARGET_RELEASE=6.12.23-android16-...-Brokestar \
JOBS=16 \
sh nftables-sm8850/scripts/build-modules.sh

# 4. package
sh nftables-sm8850/scripts/package-magisk.sh
# -> dist/nftables-sm8850-<release>.zip
```

`build-modules.sh` starts from `arch/arm64/configs/gki_defconfig`, injects
`LOCALVERSION=-Brokestar`, merges `configs/nftables.fragment`, runs `olddefconfig`, and
then hard-fails unless:

| Option | Required value |
| --- | --- |
| `CONFIG_MODVERSIONS` | `y` |
| `CONFIG_CFI_CLANG` | `y` |
| `CONFIG_DEBUG_INFO_BTF` | `y` |
| `CONFIG_NF_TABLES` | `m` |
| `CONFIG_NF_FLOW_TABLE` | `m` |
| `CONFIG_NF_CONNTRACK_BRIDGE` | `m` |
| `CONFIG_NF_FLOW_TABLE_PROCFS` | not set |
| `CONFIG_BRIDGE_NETFILTER` | not set |

`CONFIG_BRIDGE_NETFILTER` stays off because `struct nf_bridge_info` and
`SKB_EXT_BRIDGE_NF` are guarded by it in `include/linux/skbuff.h`; turning it on would
change host ABI. The three bridge modules do not reference `nf_bridge_info`, so they
compile either way.

`HOST_SYMVERS` is the one input that cannot be guessed. Without the device's
`Module.symvers` every vmlinux CRC is wrong and `insmod` fails with
`disagrees about version of symbol`. Pull it from the kernel build that produced the
boot image you are running. CI builds without it, so its artifact is a structural smoke
test — flash only a ZIP built with your own `Module.symvers`.

The 24 modules are built one `M=<dir> <name>.ko` invocation at a time, so no invocation
sees another module's exports by default. After each module is linked, the script appends
its own `Module.symvers` lines to `reports/abi-port-built-module-exports.symvers` and
passes that file as `KBUILD_EXTRA_SYMBOLS` to every later module. `modpost` records the
owning module as the object path with the extension stripped (`net/netfilter/nf_tables`),
so the filter matches on the basename with any `.ko`/`.o` suffix removed. Six modules are
on the import side of that chain and the build hard-fails if any of them exports nothing:
`nf_tables`, `nft_fib`, `nft_fib_ipv4`, `nft_fib_ipv6`, `nft_reject`, `nf_flow_table`.
The resulting `output/abi-port/modules.dep` is generated from the `depends=` field of each
`.ko`, so it reflects what was actually resolved rather than a hand-written order.

Two things happen automatically when `HOST_SYMVERS` is absent:

| Situation | What `build-modules.sh` does |
| --- | --- |
| No `HOST_SYMVERS` | adds `KBUILD_MODPOST_WARN=1`, so `scripts/Makefile.modpost` turns its missing-`Module.symvers` error into a warning |
| No `$OUT/vmlinux` | disables `CONFIG_DEBUG_INFO_BTF_MODULES`, because pahole has no vmlinux BTF to resolve module ids against; set `KEEP_BTF_MODULES=1` to override |

## Install

Flash `dist/nftables-sm8850-<release>.zip` from Magisk 20.4+ (or KernelSU) and reboot.

`customize.sh` checks the ABI, counts the modules, and compares each `.ko`'s `vermagic`
against `uname -r`. A mismatch prints a warning and continues; the loader then refuses to
`insmod` anything whose `release.txt` does not match the running kernel, so a wrong ZIP
never half-loads.

`post-fs-data.sh` is idempotent per boot, honours `sys.kernel.modules.disabled=1`, loads
the 24 modules in dependency order, and always ends in `exit 0` — it never blocks boot.
Log: `/data/local/tmp/nftables-sm8850.log`. State: `/data/adb/nftables-sm8850/.loaded`.

## Verify on device

```sh
adb shell su -c 'dmesg | grep -i -E "nf_tables|nft|flow_table"'
adb shell su -c 'cat /data/local/tmp/nftables-sm8850.log'
adb shell su -c 'lsmod | grep -c -E "^(nf_tables|nft_|nf_flow)"'   # expect 24
adb shell su -c 'nft list ruleset'
```

## Upstream tests

`tests/test_contract.py` and `tests/test_verify.py` plus `scripts/layout-probe.c` are
copied verbatim from upstream. They pin the MT6989 commit, the Fedora host package set
and `inputs/boot-image/*` evidence, so they do not run against SM8850 without being
rewritten; they are kept as the reference for what the port must eventually satisfy.
