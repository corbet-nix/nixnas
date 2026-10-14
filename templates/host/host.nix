# Your machine's real values + secrets live HERE, in your private repo.
# The public nixnas core never references this file.
#
# nixnas owns ONLY: boot / crypto / the USB store (the kernel is nixkernel's, composed by nixnas).
# Everything else — services.k3s, hardware.amdgpu, Samba/NFS, QEMU VMs, apps —
# is plain NixOS you declare in your own modules ALONGSIDE this import.
# See docs/SCOPE.md for the exact boundary.
{ ... }:
{
  nixnas = {
    enable = true;
    hostName = "nas"; # your hostname

    # SSH public keys for root: remote LUKS unlock (initrd) + admin access (booted system).
    # At least one key is REQUIRED — password login is off.
    admin.authorizedKeys = [ "ssh-ed25519 AAAA… you@host" ];

    # The initrd-SSH host key is generated and TPM2-sealed after the first successful local
    # boot. A box without a usable TPM sets `boot.remoteUnlock.enable = false` and uses its
    # local console or IPMI-SOL. Disk unlock is always passphrase-only.

    # The USB stick nixnas partitions. This is the ONLY device nixnas ever touches.
    boot.usb.device = "/dev/disk/by-id/usb-…";

    boot.secureBoot.enable = true;

    # Your LUKS members as name → device (any FS on top — ZFS/btrfs/xfs). Each opens at
    # /dev/mapper/<name>, POST-boot: the box boots reachable with the data locked, then
    # `nixnas-unlock` (over SSH) opens the whole set with ONE passphrase. nixnas never
    # formats. You MOUNT them natively below. (A fully worked example: examples/host.nix.)
    storage.unlock = {
      poolmember0 = "/dev/disk/by-id/ata-…-part1"; # a member of your ZFS pool
      archive0 = "/dev/disk/by-id/ata-…"; # a whole-disk-LUKS archive drive, etc.
    };
    storage.zfsPools = [
      "fast"
      "bulk"
    ]; # optional: import these ZFS pools (skip for non-ZFS)

    # The store's LUKS passphrase is injected by the TUI at image-build time
    # (`--pre-format-files` into the builder VM) — nothing to set here, nothing in the
    # Nix store, and a build without it fails closed.

    tailscale.enable = true;
    # Persist tailscale's identity on the stick so the box rejoins your tailnet BEFORE
    # the data pools unlock — list any other overlay/mesh-VPN client the same way.
    persist.overlayClients = [ "tailscale" ];

    # The flake this box self-updates from. Private flakes need pull auth (deploy key / netrc).
    autoUpgrade.flake = "github:you/nas-config#nas";
  };

  # ── Everything below is PLAIN NixOS — nixnas does not reinvent it ──────────────
  # ZFS datasets self-mount at their `mountpoint` property when nixnas-unlock imports
  # the pool. Foreign filesystems on unlocked mappers mount natively, hooked to the
  # unlock target (the mapper doesn't exist at boot):
  #   fileSystems."/bulk/archive" = { device = "/dev/mapper/archive0"; fsType = "xfs";
  #     options = [ "noauto" "nofail" "x-systemd.wanted-by=nixnas-storage.target" "noatime" ]; };
  #
  # Heavy service state belongs on the pools, gated on the unlock (identity —
  # machine-id, SSH host keys, and any nixnas.persist.overlayClients — is already
  # persisted on the stick by nixnas). See examples/host.nix for the bind-mount +
  # service-gating pattern. Any OTHER service declaring `serviceConfig.StateDirectory`
  # must be persisted or added to `nixnas.persist.explicitlyEphemeral` — nixnas fails
  # the build until you choose (modules/appliance/persist-enforce.nix).
  #
  # And your actual workloads are just NixOS too — you bring them:
  #   services.k3s.enable = true;   # gate it on nixnas-storage.target (examples/host.nix)
  #   services.samba.enable = true;
  #   virtualisation.libvirtd.enable = true;
  #   ...

  system.stateVersion = "25.05";

  # Your CPU (nixcpu). nixkernel takes the best kernel level this CPU runs from it (a Zen 3 /
  # Ryzen 5000 is x86_64-v3, a Zen 4 x86_64-v4 plus the AVX-512 flags of `zen4`); without it the
  # appliance keeps the x86_64-v1 build every x86-64 CPU runs. State it, do not guess it:
  # `lscpu` and /proc/cpuinfo on the box.
  nixcpu = {
    enable = true;
    arch = "x86_64";
    vendor = "amd";
    microarch = "x86_64-v3";
    cores = 8;
    threads = 16;
  };
}
