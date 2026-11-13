# nixnas — the kernel bridge: nixnas.kernel.* / nixnas.zfs.source -> nixkernel.
#
# The kernel itself is nixkernel's (corbet-nix/nixkernel): the CachyOS kernel from the
# xddxdd/nix-cachyos-kernel flake at a CPU level, its matching ZFS, the source's binary cache,
# the refusal of a level the declared CPU (nixcpu) cannot run, and the kernel floors other
# domains supply. This file imports that module and translates nixnas's older option surface onto
# it, nothing more. `nixnas.kernel.{variant,march,lto}` and `nixnas.zfs.source` are kept as thin,
# deprecated aliases so existing hosts evaluate unchanged; new hosts set `nixkernel.*` directly
# (a direct `nixkernel.*` definition wins over everything below, which is all `mkDefault`).
#
# The level: a host that sets `kernel.march` gets exactly that level (forced, as always). A host
# that leaves it unset and declares its CPU in nixcpu gets nixkernel's choice from that CPU, with
# `x86_64-v1` as the last entry of the preference so a nixnas host stays on a CachyOS kernel. A host
# with neither keeps the old default, `x86_64-v1`.
#
# What the bridge keeps EXACTLY as nixnas hosts always had it, so that moving the mechanism
# changes no built system:
#   - nixkernel's fallback entry, post-boot CPU check, THP and initrd AES-NI adjustments stay off
#     (each is a per-host decision a nixnas host may now opt into through `nixkernel.*`);
#   - the source's cache is declared as `nix.settings.substituters`/`trusted-public-keys`, the form
#     nixnas has always used, with the values read from nixkernel's own options, instead of
#     nixkernel's `extra-substituters` form (`nixkernel.cache.enable` stays off).
#
# THE f2fs KERNEL FLOOR. The floor is owned by nixfs (lib/catalogue.nix,
# filesystems.f2fs.compression.requiredKernel -- the same fact nixvault enforces at runtime for its
# own vault); nixkernel enforces floors that others supply. f2fs is used under that recipe whenever
# this host formats its USB store (`usb` mode, always -- modules/boot/disk.nix). A `hot`-mode MAIN's
# own /nix (modules/store/location.nix) is a separate, operator-chosen filesystem and is
# deliberately not covered here: it never applies this compression recipe at all.
#
# `nixfsCatalogue` and `nixkernelModule` are plain closure arguments, applied by modules/default.nix
# at import time (never `_module.args` -- see that file's header for why).
{ nixfsCatalogue, nixkernelModule }:
{
  config,
  lib,
  options,
  ...
}:
let
  cfg = config.nixnas;
  f2fsInUse = cfg.store.location == "usb";
  userSet = opt: opt.highestPrio < 1500;
  cpuDeclared = options ? nixcpu && config.nixcpu.enable;
  aliases = lib.filter (n: userSet options.nixnas.kernel.${n}) [
    "variant"
    "march"
    "lto"
  ];
in
{
  imports = [ nixkernelModule ];

  config = lib.mkIf cfg.enable {
    nixkernel = {
      enable = lib.mkDefault true;
      line = lib.mkDefault cfg.kernel.variant;
      lto = lib.mkDefault (cfg.kernel.lto != "none");
      preference = lib.mkDefault [
        "znver5"
        "zen4"
        "x86_64-v4"
        "x86_64-v3"
        "x86_64-v1"
      ];
      level = lib.mkIf (userSet options.nixnas.kernel.march || !cpuDeclared) (
        lib.mkDefault cfg.kernel.march
      );
      zfs.cachyos = lib.mkDefault (cfg.zfs.source == "cachyos");
      fallback.enable = lib.mkDefault false;
      verify.enable = lib.mkDefault false;
      transparentHugepage = lib.mkDefault null;
      initrdAesni = lib.mkDefault false;
      cache.enable = lib.mkDefault false;
      # The kernel maintainer's cache and key (the pair the fleet hosts declare: infra lib/nix-cache-endpoints.nix,
      # restored 2026-11-02). nixkernel carries no default pair since its commit 55b8c09.
      cache.substituter = lib.mkDefault "https://cache.lantian.pub/lantian";
      cache.publicKey = lib.mkDefault "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ=";
      floors = lib.mkIf f2fsInUse {
        f2fs-compression = {
          version = nixfsCatalogue.filesystems.f2fs.compression.requiredKernel;
          reason = ''
            f2fs's compression release/reserve block accounting (nixfs's lib/catalogue.nix,
            filesystems.f2fs.compression.requiredKernel; docs/STORAGE.md §5) -- this nixnas host formats
            or mounts its f2fs store under that recipe (store.location = "usb"), so an under-floor kernel
            would silently mishandle the release pass'';
        };
      };
    };

    # The running system pulls the CachyOS kernel + its updates from the source's cache, so
    # an update never recompiles it on the box (see the header for why this form).
    nix.settings.substituters = lib.mkIf (!config.nixkernel.cache.enable) [
      config.nixkernel.cache.substituter
    ];
    nix.settings.trusted-public-keys = lib.mkIf (!config.nixkernel.cache.enable) [
      config.nixkernel.cache.publicKey
    ];

    warnings =
      lib.optional (aliases != [ ])
        "nixnas.kernel.{${lib.concatStringsSep "," aliases}} are deprecated aliases of nixkernel.{line,level,lto}; set nixkernel.* directly (docs/KERNEL.md)."
      ++ lib.optional (userSet options.nixnas.zfs.source) "nixnas.zfs.source is a deprecated alias of nixkernel.zfs.cachyos; set that directly (docs/KERNEL.md).";
  };
}
