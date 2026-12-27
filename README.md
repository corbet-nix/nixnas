# nixnas

<!-- ccid:security:begin (rendered by ccid render; do not edit by hand) -->
**Security and dependencies:** watched by Renovate (with OSV vulnerability alerts); an update is merged only when its tests pass. See the [security policy](SECURITY.md).
<!-- ccid:security:end -->

nixnas turns a NixOS configuration into a USB-bootable NAS appliance. It supplies the
on-stick disk layout, the encrypted OS store, the appliance runtime defaults, and the
post-boot unlock of the operator's existing LUKS data members. Workloads — containers,
shares, VMs, GPU passthrough — remain plain NixOS declared by the operator in the same
host.

nixnas is one repository in a family of `nix*` flakes that each own one concern of a
NixOS fleet. It consumes `nixkernel` (kernel selection), `nixram` (memory subsystem),
`nixboot` (loader, Secure Boot, remote unlock, generations), `nixluks` (LUKS volume
declarations and the initrd open chain) and `nixfs` (the f2fs compression recipe) as
flake inputs, and packages the released `cnsb` terminal UI. It does not implement those concerns
itself. No sibling `nix*` repository lists `nixnas` as a flake input.

## What it provides

- **USB store (`usb` mode, default).** `modules/boot/disk.nix` declares a GPT disk with a
  FAT ESP and a LUKS2 + f2fs store. The root filesystem is tmpfs (declared in
  `modules/boot/disk.nix`, maintained by `modules/boot/impermanence.nix`); only `/nix`
  and the ESP persist. When
  `store.preload` is on (the default in `usb` mode), a service warms the booted closure
  into RAM after boot.
- **Hot store (`hot` mode).** `modules/store/location.nix` mounts the MAIN system's
  `/nix` and `/` from the operator's own encrypted storage in the initrd. This mode has
  no tmpfs root. The initrd opens the declared LUKS members with the operator's
  passphrase; TPM is not used for a LUKS keyslot.
- **Existing storage.** `modules/storage/connect.nix` opens `storage.unlock` members
  post-boot through `nixnas-unlock`, imports `storage.zfsPools`, and raises
  `nixnas-storage.target`. nixnas only opens and imports; mounting remains native NixOS
  (`fileSystems`, `boot.zfs`), and nixnas never creates, formats, or destroys data
  storage.
- **Identity and access.** In `usb` mode, `modules/appliance/identity.nix` persists
  machine-id, the running SSH host key, `/var/lib/nixos`, and `persist.overlayClients`
  state on `/nix/persist`. `modules/appliance/ssh.nix` enables key-only sshd.
  `modules/appliance/auth.nix` uses the store passphrase as the console password for
  `root` and for the optional `auth.adminUser`.
- **Boot stance.** `modules/boot/nixboot.nix` translates `nixnas.boot.*` and
  `nixnas.admin.authorizedKeys` into `nixboot.*`. The loader, Secure Boot, initrd-SSH
  remote unlock, generation retention, and boot counting are nixboot's.
- **Build-time gates.** `modules/store/budget.nix` fails the build when the toplevel
  closure exceeds `store.maxClosureBytes`. `modules/appliance/persist-enforce.nix`
  fails the build when a `StateDirectory`-bearing service is neither persisted nor listed
  in `persist.explicitlyEphemeral` (usb mode only).
- **Image outputs.** `packages.image` builds the demo `.raw` with disko;
  `packages.imageScript` builds it through disko's image-builder VM. `packages.tui`
  and `packages.tui-musl` are the released `cnsb` program.

## Store modes

| | `usb` (default) | `hot` |
|---|---|---|
| OS `/nix` | LUKS2 + f2fs partition on the stick, formatted at image build | `store.hot.device` on operator storage, mounted in the initrd |
| OS `/` | tmpfs, repopulated from the store each boot | `store.root.device`, an ordinary persistent filesystem |
| Stick contents | the ESP and the `/nix` store | the shared ESP |
| Unlock | store passphrase at boot; no TPM disk keyslot | operator passphrase in the initrd for `store.hot.unlock` and `store.root.unlock` |
| Data members | locked at boot; opened by `nixnas-unlock` | opened in the initrd with the same passphrase; `nixnas-storage.target` raises at boot |

## Runtime tools

| Tool | Provided by | Purpose |
|---|---|---|
| `nixnas-unlock` | `modules/storage/connect.nix` | Raise `nixnas-storage.target`, surface password prompts, report failed members. |
| `nixnas-switch` | `modules/appliance/switch.nix` | Run `switch-to-configuration` detached in a transient unit and report its result. |
| `nixnas-enroll-sb` | `modules/boot/nixboot.nix` | Wrapper around nixboot's enrollment tool; installed on usb-mode systems. |
| `nixnas-escrow-recovery` | `modules/crypto/recovery-escrow.nix` | Hub-side tool that adds a break-glass LUKS keyslot and escrows the key to Vaultwarden; exposed as `system.build.nixnasEscrowRecovery`. |
| `nixnas-recovery-status` | `modules/crypto/recovery-escrow.nix` | Read-only keyslot count; installed when `crypto.recovery.vaultwardenUrl` is set. |
| `nixnas-f2fs-release-cblocks` | `modules/lib/f2fs-release-cblocks.nix` | Release reserved blocks for f2fs-compressed files; called by a timer and by the Nix post-build hook. |

`nixnas-switch` usage:

```text
nixnas-switch [switch|boot|test] [--generation <store-path>]
```

## Options

All options are declared in `modules/options.nix` under `nixnas.*`. Types and defaults
below are taken from that file.

### Core

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.enable` | `bool` | `false` | Enable the nixnas appliance module. |
| `nixnas.hostName` | `str` | required | Machine hostname, used as the default `networking.hostName`. |

### Boot

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.boot.tries` | `ints.positive` | `3` | Boot-counting attempts a new generation gets before fallback. |
| `nixnas.boot.keepGenerations` | `ints.positive` | `4` | Number of normal boot entries retained. |
| `nixnas.boot.lanzabootePackage` | `nullOr package` | `null` | Exact `lzbt` package for nixboot's capacity-aware installer; required when Secure Boot is enabled. |
| `nixnas.boot.consolePrimary` | `enum { "video", "serial" }` | `"video"` | Console that becomes `/dev/console`; both consoles remain on the kernel command line. |
| `nixnas.boot.secureBoot.enable` | `bool` | `false` | Enable UEFI Secure Boot with operator-owned keys via lanzaboote. |
| `nixnas.boot.secureBoot.keysSops` | `nullOr path` | `null` | Build-machine sops path to the Secure Boot `db` signing key. |
| `nixnas.boot.secureBoot.opromPolicy` | `enum { "tpm-eventlog", "microsoft", "none" }` | `"none"` | How `nixnas-enroll-sb` treats Option ROMs. |
| `nixnas.boot.remoteUnlock.enable` | `bool` | `true` | Enable TPM-gated initrd SSH for a headless passphrase unlock. |
| `nixnas.boot.usb.device` | `str` | `"/dev/vda"` | Target device for the disko image; the only device nixnas partitions. |
| `nixnas.boot.usb.imageSizeGiB` | `ints.positive` | `8` | Image and stick size in GiB when `imageSize` is null. |
| `nixnas.boot.usb.imageSize` | `nullOr str` | `null` | Byte-precise image size that overrides `imageSizeGiB`. |
| `nixnas.boot.usb.espSizeMiB` | `ints.positive` | `1024` | FAT ESP size in MiB. |
| `nixnas.boot.usb.luksPassphraseFile` | `nullOr str` | `null` | Path inside the image-builder VM to the store's LUKS passphrase file; null uses `/tmp/nixnas-luks.key`. |

### Kernel and ZFS

These options are deprecated aliases; the kernel is selected by `nixkernel`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.kernel.variant` | `enum { "latest", "lts", "server", "hardened" }` | `"latest"` | Deprecated alias of `nixkernel.line`. |
| `nixnas.kernel.march` | `enum { "x86_64-v1", "x86_64-v2", "x86_64-v3", "x86_64-v4", "zen4" }` | `"x86_64-v1"` | Deprecated alias of `nixkernel.level`. |
| `nixnas.kernel.lto` | `enum { "none", "thin", "full" }` | `"thin"` | Deprecated alias of `nixkernel.lto`. |
| `nixnas.zfs.source` | `enum { "cachyos", "upstream" }` | `"cachyos"` | Deprecated alias of `nixkernel.zfs.cachyos`. |

### Network

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.network.dhcp` | `bool` | `true` | DHCP on physical Ethernet links in stage 2 via a networkd catch-all unit. |

### Crypto

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.crypto.recovery.vaultwardenUrl` | `nullOr str` | `null` | Vaultwarden base URL for escrowing a break-glass recovery key. |
| `nixnas.crypto.recovery.credsSops` | `nullOr path` | `null` | Build-machine sops path to the Vaultwarden API credentials. |

### Storage

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.storage.unlock` | `attrsOf (strMatching "/dev/disk/by-id/.+")` | `{ }` | LUKS data members to open post-boot, as `name → device`. |
| `nixnas.storage.zfsPools` | `listOf str` | `[ ]` | ZFS pools to import as part of the post-boot unlock. |

### Store

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.store.location` | `enum { "usb", "hot" }` | `"usb"` | Where the OS `/nix` store lives. |
| `nixnas.store.hot.device` | `nullOr str` | `null` | `hot` mode: device or dataset for the MAIN `/nix`. |
| `nixnas.store.hot.fsType` | `str` | `"zfs"` | Filesystem of `store.hot.device`. |
| `nixnas.store.hot.zfsMountpoint` | `enum { "legacy", "property" }` | `"legacy"` | Root-on-ZFS mount shape for `store.hot.device`. |
| `nixnas.store.hot.unlock` | `attrsOf (strMatching "/dev/disk/by-[a-z]+/.+")` | `{ }` | LUKS members the initrd opens to reach the hot store. |
| `nixnas.store.hot.zpool` | `nullOr str` | `null` | Pool the initrd imports before mounting `store.hot.device`. |
| `nixnas.store.hot.db` | `nullOr str` | `null` | ZFS dataset for `/nix/var/nix/db`. |
| `nixnas.store.root.device` | `nullOr str` | `null` | `hot` mode: device or dataset for the MAIN `/`. |
| `nixnas.store.root.fsType` | `str` | `"zfs"` | Filesystem of `store.root.device`. |
| `nixnas.store.root.zfsMountpoint` | `enum { "legacy", "property" }` | `"legacy"` | Root-on-ZFS mount shape for `store.root.device`. |
| `nixnas.store.root.zpool` | `nullOr str` | `null` | Pool the initrd imports before mounting `store.root.device`. |
| `nixnas.store.root.unlock` | `attrsOf (strMatching "/dev/disk/by-[a-z]+/.+")` | `{ }` | Extra LUKS members the initrd opens to reach `/`. |
| `nixnas.store.preload` | `bool` | `store.location == "usb"` | Warm the booted closure into RAM after boot. |
| `nixnas.store.maxClosureBytes` | `nullOr ints.positive` | `null` | Build-time budget for the host toplevel closure, in bytes. |
| `nixnas.store.persistLogs` | `bool` | `false` | Persist the journal to the stick instead of RAM. |
| `nixnas.store.extraPackages` | `listOf package` | `[ ]` | Extra packages for a usb-mode appliance. |

### Admin, auth, Tailscale and persistence

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixnas.admin.authorizedKeys` | `listOf str` | `[ ]` | SSH public keys for root on the running system and in the initrd. |
| `nixnas.auth.adminUser` | `nullOr str` | `null` | Optional normal wheel user with the same passphrase hash and SSH keys. |
| `nixnas.tailscale.enable` | `bool` | `false` | Enable Tailscale. |
| `nixnas.tailscale.authKeySops` | `nullOr path` | `null` | sops path to the Tailscale auth key. |
| `nixnas.persist.overlayClients` | `listOf str` | `[ ]` | usb mode only: overlay clients whose `/var/lib/<name>` is persisted. |
| `nixnas.persist.explicitlyEphemeral` | `listOf str` | `[ ]` | usb mode only: services whose `StateDirectory` may be discarded. |

## Usage

`nixosModules.nixnas` does not bundle disko, lanzaboote, impermanence, or nixluks.
A consumer composes those per `nixosConfiguration`, as the flake's own demo and matrix
configurations do. Hot mode additionally requires `nixluks.nixosModules.nixluks` and
`nixluks.nixosModules.initrd`.

### Flake

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixos-25.05";
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impermanence.url = "github:nix-community/impermanence";
    nixnas = {
      url = "git+https://example.org/OWNER/nixnas.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self, nixpkgs, nixpkgs-stable, nix-cachyos-kernel,
      disko, lanzaboote, impermanence, nixnas, ... }:
    let
      host = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          lanzaboote.nixosModules.lanzaboote
          impermanence.nixosModules.impermanence
          nixnas.nixosModules.nixnas
          ({ pkgs, ... }: {
            nixnas.boot.lanzabootePackage =
              lanzaboote.packages.${pkgs.stdenv.hostPlatform.system}.lzbt;
          })
          { nixpkgs.overlays = [ nix-cachyos-kernel.overlays.pinned ]; }
          ./host.nix
        ];
      };
    in
    {
      nixosConfigurations.host-a = host;
      packages.x86_64-linux.image = host.config.system.build.diskoImages;
    };
}
```

The image-builder VM is built from `nixpkgs-stable`; see `templates/host/flake.nix` for
the complete `disko.imageBuilder` wiring.

### Host configuration

```nix
{ ... }:
{
  nixram.level = "8G";

  nixnas = {
    enable = true;
    hostName = "host-a";
    admin.authorizedKeys = [ "ssh-ed25519 AAAA... user@host-a" ];
    boot.usb.device = "/dev/disk/by-id/usb-EXAMPLE";
    boot.secureBoot.enable = true;
    storage.unlock = {
      archive0 = "/dev/disk/by-id/ata-EXAMPLE";
    };
    storage.zfsPools = [ "tank" ];
  };

  networking.hostId = "0a1b2c3d";
  system.stateVersion = "25.05";
}
```

`nixram.level` is required by nixram and is not a nixnas option. `templates.host`
scaffolds a private host flake (`nix flake init -t <nixnas-flake>#host`); a fuller
storage example is in `examples/host.nix`.

With `boot.usb.luksPassphraseFile = null`, the store passphrase is injected into the
image-builder VM through `imageScript --pre-format-files`; a build without the injected
file fails at `luksFormat`.

### Build and evaluate

```sh
nix build .#packages.x86_64-linux.image
nix build .#checks.x86_64-linux.demo-toplevel
nix flake check
```

## Flake outputs

| Output | Value |
|---|---|
| `nixosModules.nixnas` | The appliance module. Imports nixram and nixboot, and includes nixkernel's NixOS module parameterised with `nixfs.lib.catalogue`. |
| `nixosModules.default` | Alias of `nixosModules.nixnas`. |
| `nixosConfigurations.demo` | Zero-secret demo host in usb mode. |
| `nixosConfigurations.demo-hot` | Hot-mode demo. |
| `nixosConfigurations.demo-hot-zfs` | ZFS hot-mode demo. |
| `nixosConfigurations.demo-upgrade-soak` | Generation-soak demo. |
| `nixosConfigurations.matrix-stick-4g`, `matrix-stick-16g`, `matrix-stick-32g` | Stick-size evaluation variants. |
| `nixosConfigurations.matrix-hot-ext4` | Hot mode with an ext4 store. |
| `nixosConfigurations.matrix-hot-zfs-property` | Mixed ZFS mount shapes (root property, `/nix` legacy). |
| `nixosConfigurations.matrix-persist-nested` | Nested `StateDirectory` regression variant. |
| `packages.image` | The demo `.raw` built by disko. |
| `packages.imageScript` | The demo image built through disko's VM script. |
| `packages.escrow-recovery` | `nixnas-escrow-recovery` from the demo configuration. |
| `packages.tui`, `packages.tui-musl` | The released static `cnsb` binary (`nsb`); `tui` adds the device tools to its `PATH`. |
| `packages.vm-hot-boot`, `packages.vm-zfs-hot` | NixOS VM tests; `x86_64-linux` only. |
| `checks.*` | See [Checks](#checks). |
| `devShells.default` | Build-hub toolchain: sbsigntool, systemdUkify, tpm2-tools, cryptsetup, squashfsTools, sops, age, bitwarden-cli, jq. |
| `formatter` | `nixfmt-rfc-style`. |
| `templates.host` | Scaffold for a private host overlay that imports nixnas. |

## Checks

`checks` is defined for `x86_64-linux`.

A check of a system builds it on nixpkgs' own kernel and ZFS (nixkernel off), which `cache.nixos.org` serves, so no run
compiles a kernel. The systems as declared, with the CachyOS kernel, are evaluated to their derivations by
`nix flake check` (they are `nixosConfigurations`); the VM suites below boot that kernel.

| Check | Verifies |
|---|---|
| `demo-toplevel` | The demo system toplevel builds. |
| `demo-closure-budget` | The demo closure is within `nixnas.store.maxClosureBytes` (4 GiB in the demo). |
| `demo-hot-toplevel` | The hot-mode demo builds. |
| `tui-build` | `packages.tui` builds. |
| `demo-hot-zfs-toplevel` | The ZFS hot-mode topology builds. |
| `demo-upgrade-soak-toplevel` | The upgrade-soak configuration evaluates and builds. |
| `matrix-stick-4g-toplevel` | The 4 GiB stick variant builds. |
| `matrix-stick-16g-toplevel` | The 16 GiB stick variant builds. |
| `matrix-stick-32g-toplevel` | The 32 GiB stick variant builds. |
| `matrix-hot-ext4-toplevel` | The ext4 hot-mode variant builds. |
| `matrix-hot-zfs-property-toplevel` | The mixed ZFS mount-shape variant builds. |
| `matrix-persist-nested-toplevel` | A `StateDirectory` nested under a bind-mounted ancestor is accepted by the persistence gate. |

## Tests

The checks above are evaluated by `nix flake check`. The VM suites are separate.

- `.ci/vm-test.sh <stage>` runs one stage: `boot`, `matrix`, `soak`,
  `fail-power-cut`, `fail-pool-absent`, `fail-no-tpm`, `hot-boot`, or `zfs-hot`.
  It requires a usable `/dev/kvm`. The `boot` stage builds `.#image` and runs
  `test/seal-3boot-test.sh` twice, once normally and once with `--tamper`.
  `hot-boot` and `zfs-hot` build `.#vm-hot-boot` and `.#vm-zfs-hot`.
- `.ci/run-cached.sh` runs the declared check selection through the shared ccid runner;
  `.ci/ccid.toml` defines the selections (`native`, `eval`, `list`, `all-systems`,
  `matrix-build`, `syntax`, `configuration`) and the VM checks.
- `.forgejo/workflows/ci.yml` runs the `verify` job on push to main, on pull request,
  and on manual dispatch. `.forgejo/workflows/vm.yml` runs the VM jobs on manual
  dispatch only.
- `test/boot-vm.sh` boots a built `.raw` under QEMU with OVMF and swtpm.
- `test/seal-3boot-test.sh` proves the TPM-sealed initrd SSH host key across three
  boots; `--tamper` proves that a different TPM fails closed.
- `test/hot-boot-test.sh` and `test/hot-boot-zfs-test.sh` prove the hot-mode initrd
  unlock and mounts. They need root and run inside the NixOS VM tests in CI.
- `test/upgrade-soak-test.sh` runs five generation cycles and checks UKI pruning
  against `keepGenerations`.
- `test/failure-injection-test.sh` provides `power-cut-mid-write`, `pool-absent`, and
  `no-tpm`.
- `test/assert-no-failed-units.sh` is sourced by the suites to require an empty
  `systemctl --failed` on every booted system.
- `test/verify-image.nix`, `test/verify-sealed-hostkey.nix`,
  `test/verify-recovery.nix`, and `test/verify-writes.nix` are development-only
  in-image self-checks included in the demo configuration; they are not `checks.*`
  outputs.
- `scripts/verify-f2fs-store.sh` checks the f2fs compression assumptions on a loop
  device. It requires root and a kernel with f2fs.

## Integration with sibling repositories

| Input | Kind | Used for |
|---|---|---|
| `nixkernel` | family | Kernel line, level, LTO, and ZFS; its NixOS module is imported by `modules/boot/kernel.nix`. |
| `nixram` | family | Memory subsystem; its NixOS module is composed by `nixosModules.nixnas`. |
| `nixboot` | family | Loader, Secure Boot, initrd-SSH remote unlock, generations, and boot counting. |
| `nixluks` | family | LUKS volume declarations and the initrd open chain. Composed per `nixosConfiguration`, not bundled by `nixosModules.nixnas`. |
| `nixfs` | family | The f2fs compression catalogue, consumed as `nixfs.lib.catalogue`. |
| `nix-cachyos-kernel` | external | The CachyOS kernel overlay that provides `pkgs.cachyosKernels`. |
| `disko`, `lanzaboote`, `impermanence` | external | Disk layout, Secure Boot loader, and the persistence module. Composed per `nixosConfiguration`. |
| `nixpkgs`, `nixpkgs-stable` | external | System packages; `nixpkgs-stable` builds the image-builder VM. |

`nixcpu` is not a flake input. A consumer may compose `nixcpu.nixosModules.nixcpu`;
when it is present, nixkernel derives the kernel level from the declared CPU. The
design documents also describe `nixdeploy` (delivery) and `nixrescue` (recovery) as
separate concerns; neither is a flake input of this repository.

## License

`MIT OR Apache-2.0`: [LICENSE-MIT](LICENSE-MIT) or [LICENSE-APACHE](LICENSE-APACHE), at your choice.

Contributions are accepted under the same license.
