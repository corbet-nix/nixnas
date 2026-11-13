# The tests that need root (losetup, cryptsetup, mount, zpool) as NixOS VM tests: the commands run
# as root INSIDE the test guest, so a CI runner needs only /dev/kvm (nested virtualisation lets the
# guest boot the system under test with QEMU, as test/*.sh do). The scripts under test/ run unchanged;
# the guest's `nix` is a thin wrapper that answers the toplevel builds with the store paths this
# derivation already realised (a guest has no evaluator input and no network), and passes
# `nix copy` through to the real nix.
{ self, pkgs }:
let
  inherit (pkgs) lib;
  hot = self.nixosConfigurations.demo-hot;
  zfs = self.nixosConfigurations.demo-hot-zfs;
  top = hot.config.system.build.toplevel;
  topVideo =
    (hot.extendModules {
      modules = [ ({ lib, ... }: { nixnas.boot.consolePrimary = lib.mkForce "video"; }) ];
    }).config.system.build.toplevel;
  topZfs = zfs.config.system.build.toplevel;
  # test/hot-boot-zfs-test.sh asks `nix eval` whether the ZFS initrd branch is active: decided here.
  zfsInInitrd = zfs.config.boot.initrd.supportedFilesystems.zfs or false;

  nixWrapper = pkgs.writeShellScriptBin "nix" ''
    case "$*" in
      *--expr*) echo ${topVideo} ;;
      build*demo-hot-zfs*toplevel*) echo ${topZfs} ;;
      build*demo-hot*toplevel*) echo ${top} ;;
      eval*supportedFilesystems*) echo '{"zfs":${lib.boolToString zfsInInitrd}}' ;;
      *) exec ${pkgs.nix}/bin/nix "$@" ;;
    esac
  '';

  mkTest =
    { name, command, paths, extraPackages ? [ ], zfsSupport ? false }:
    assert lib.assertMsg (!zfsSupport || zfsInInitrd) "demo-hot-zfs initrd has no ZFS";
    pkgs.testers.runNixOSTest {
      name = "nixnas-${name}";
      nodes.machine =
        { ... }:
        {
          virtualisation = {
            memorySize = 8192;
            cores = 4;
            diskSize = 24576;
            additionalPaths = paths ++ [ self ];
            qemu.options = [ "-cpu" "host" ];
          };
          boot.kernelModules = [ "kvm-amd" "kvm-intel" ];
          boot.supportedFilesystems = lib.optional zfsSupport "zfs";
          networking.hostId = "8425e349";
          nix.settings.experimental-features = [ "nix-command" "flakes" ];
          environment.systemPackages =
            [ nixWrapper pkgs.qemu_kvm pkgs.gptfdisk pkgs.cryptsetup pkgs.e2fsprogs pkgs.dosfstools pkgs.util-linux pkgs.openssh ]
            ++ extraPackages;
        };
      testScript = ''
        machine.wait_for_unit("multi-user.target")
        machine.succeed("test -c /dev/kvm")
        machine.succeed("cd ${self} && ${command}", timeout=7200)
      '';
    };
in
{
  vm-hot-boot = mkTest {
    name = "hot-boot";
    paths = [ top topVideo ];
    command = "FLAKE=. PASS=nixnas-hot bash test/hot-boot-test.sh";
  };
  vm-zfs-hot = mkTest {
    name = "zfs-hot";
    paths = [ topZfs ];
    zfsSupport = true;
    extraPackages = [ pkgs.zfs ];
    command = "FLAKE=. PASS=nixnas-hot bash test/hot-boot-zfs-test.sh";
  };
}
