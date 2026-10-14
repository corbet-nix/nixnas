# nixnas — KERNEL.md (the kernel, via nixkernel)

The kernel is not nixnas's mechanism any more: it is [nixkernel](https://git.corbet.ch/corbet-nix/nixkernel)'s
(the CachyOS kernel from [`xddxdd/nix-cachyos-kernel`](https://github.com/xddxdd/nix-cachyos-kernel) with
its matching `zfs_cachyos`, the source's binary cache, the CPU-level refusal and the kernel floors).
nixnas composes nixkernel inside `nixosModules.nixnas`, and `modules/boot/kernel.nix` bridges the older
`nixnas.kernel.*` options onto it. The kernel source itself stays a flake input of the host: apply its
`overlays.pinned`, which adds `pkgs.cachyosKernels`, the set nixkernel reads. Its nixpkgs must not
follow yours (the cache holds the kernels only for the source's own pin). The storage/boot model is in
[`ARCHITECTURE.md`](ARCHITECTURE.md), appliance tuning in [`OPTIMIZATIONS.md`](OPTIMIZATIONS.md).

## 1. The bridge

| nixnas option (deprecated alias) | nixkernel option | Note |
|---|---|---|
| `kernel.variant` (`latest`) | `line` | |
| `kernel.march` (`x86_64-v1`) | `level` | set: forced as before; unset: see below |
| `kernel.lto` (`thin`) | `lto` | `none` = `false`; `thin` and `full` select the same published build |
| `zfs.source` (`cachyos`) | `zfs.cachyos` | `upstream` = `false`: stock ZFS, so the line must stay under the OpenZFS kernel cap (`lts`) |

A host that sets one of these gets an evaluation warning naming the nixkernel option to use instead.
Setting `nixkernel.*` directly always wins: the bridge only sets defaults.

**The level.** A host that sets `kernel.march` gets that level. A host that leaves it unset and
declares its CPU in [nixcpu](https://git.corbet.ch/corbet-nix/nixcpu-corbet-ch) gets nixkernel's
choice from that CPU, with `x86_64-v1` last in the preference so a nixnas host stays on a CachyOS
kernel. A host with neither keeps the old default, `x86_64-v1`, which every x86-64 CPU runs.
nixkernel refuses any level above `x86_64-v1` that the declared CPU cannot run, so a host that forces
`x86_64-v3` (a Zen 3 / Ryzen 5000) must declare `nixcpu.microarch = "x86_64-v3"`, and `zen4` needs
`nixcpu.features` as well. That refusal is the point: a kernel built for a CPU level the processor
lacks does not boot.

**Kept as nixnas hosts always had it.** nixkernel's fallback boot entry, its post-boot CPU check
(`nixkernel-verify`), its THP and initrd AES-NI adjustments are off on nixnas hosts by default (each is
a host decision, made through `nixkernel.*`), and the source's cache is declared in the form nixnas has
always used (`nix.settings.substituters`/`trusted-public-keys`, values from nixkernel). A host moved
onto the bridge builds the same system as before.

## 2. The failsafe model (this, not the software choice, is the safety)

A failed kernel/ZFS update must never throw the box off the rails. Two independent safety nets:

- **OS — generation rollback.** Every update is a new generation with its own signed UKI; the previous
  known-good generation stays bootable. A kernel that won't boot, or a `zfs_cachyos` that won't build,
  is caught here: **boot-counting × lanzaboote** auto-reverts after repeated boot failure, and the
  **generation menu** is the guaranteed manual fallback. This makes "the CachyOS ZFS may fail to compile
  from time to time" a non-event: the build fails on the *build machine* (caught before flash), or a bad
  pull can roll back. The OVMF boot-chain suite checks the firmware boot-count path and requires
  the post-bless verifier to pass under enforced operator-owned Secure Boot keys. Exhausting a
  deliberately failed generation's tries and observing automatic selection of the previous one
  remains an explicit experiment; the generation menu is the proven fallback today.
- **Pool — scrub + snapshots + backups.** Rollback protects the OS, **not data already written to the
  pool**. The only risk class it can't undo is *silent on-disk corruption* — low-probability for a
  *compat* fork (its patches are kernel-API shims, not ZIO/on-disk-format changes; ZFS's historical
  silent-corruption bugs came from upstream *feature* work), and covered the same structural way: regular
  `zfs scrub` (detects it), snapshots, and the off-box backups. Standard ZFS hygiene, owned by the
  operator.
- **Build-then-test-then-flash.** The image (kernel included) is built and **QEMU-booted on the local TUI
  machine before it ever reaches the stick** — so a non-building/non-booting kernel never ships.

## 3. F2FS + the CachyOS kernel

The store is f2fs-zstd:22 (STORAGE.md). The CachyOS kernel inherits nixpkgs' f2fs config plus the
CachyOS patchset; `F2FS_FS_ZSTD` (`default y` under compression) holds. It is proven at RUNTIME by
the `verify-image` self-check in the built image (an eval-time kernel-config assertion is not
reliable for externally-packaged kernels — STORAGE.md §5); `f2fs` + `crc32` ride in the initrd
(STORAGE.md §4). ZFS stays out of stage 1 (post-boot import via nixnas-unlock); f2fs is the only
stage-1 filesystem.

The f2fs compression recipe needs a minimum kernel (nixfs's `lib/catalogue.nix`,
`filesystems.f2fs.compression.requiredKernel`). The bridge hands it to nixkernel as the floor
`f2fs-compression` whenever the host formats its USB store, and nixkernel refuses a kernel below it.

## Sources
- [`xddxdd/nix-cachyos-kernel`](https://github.com/xddxdd/nix-cachyos-kernel) — packages, `overlays.pinned`,
  cache `attic.xuyh0120.win/lantian`, the `zfs_cachyos` "may fail to compile" caveat.
- [nixkernel](https://git.corbet.ch/corbet-nix/nixkernel) — levels, guards, cache and floors (its `docs/index.md`).
- OpenZFS kernel cap: nixpkgs `zfs/generic.nix` `kernelMaxSupportedMajorMinor`.
