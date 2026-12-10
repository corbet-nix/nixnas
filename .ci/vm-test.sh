#!/usr/bin/env bash
# The nixnas VM tests, run by Forgejo jobs on a runner of the label `linux`: no root, no
# hosted runner. QEMU runs under KVM (/dev/kvm is world-usable on the runner host); qemu, swtpm, OpenSSH and the
# Secure-Boot OVMF firmware come from the flake's own nixpkgs input, so the test needs nothing
# installed on the host.
#
#   boot    build the demo image, then boot it in QEMU + OVMF + swtpm: enroll, seal, initrd unseal,
#           and the fail-closed --tamper proof (test/seal-3boot-test.sh)
#   matrix  eval-only proof of the operator-persona variants (test/matrix-eval-test.sh)
#   soak    N generation cycles, UKI pruning, store-growth table (test/upgrade-soak-test.sh)
#
#   fail-power-cut / fail-pool-absent / fail-no-tpm   the failure-injection runs (test/failure-injection-test.sh; no root)
#   hot-boot / zfs-hot   the tests that need root (losetup, cryptsetup, mount, zpool): NixOS VM tests
#           (nix/vm-tests.nix) whose commands run as root INSIDE the guest; the runner needs only /dev/kvm
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
stage=${1:?usage: vm-test.sh boot|matrix|soak|fail-*|hot-boot|zfs-hot}

for f in test/*.sh; do bash -n "$f"; done

if [ "$stage" = matrix ]; then
  FLAKE=. exec test/matrix-eval-test.sh
fi

# The kernel is never compiled here (owner rule): every kernel the stage will boot must already be
# in a binary cache. --max-jobs 0 with no builders makes a missing kernel fail at once instead of
# starting a compile; the toplevel built afterwards then only has small derivations left to build.
require_cached_kernel() {
  local cfg
  for cfg in "$@"; do
    nix build --no-link --max-jobs 0 --builders '' \
      ".#nixosConfigurations.$cfg.config.boot.kernelPackages.kernel" \
      ".#nixosConfigurations.$cfg.config.boot.kernelPackages.kernel.modules" >/dev/null 2>&1 \
      || { echo "kernel not in cache: nixosConfigurations.$cfg needs a kernel no configured substituter has; refusing to compile it (bump the nix-cachyos-kernel input to the fleet's rev)" >&2; exit 1; }
  done
}
case "$stage" in
  hot-boot) require_cached_kernel demo-hot ;;
  zfs-hot) require_cached_kernel demo-hot-zfs ;;
  soak) require_cached_kernel demo-upgrade-soak ;;
  *) require_cached_kernel demo ;;
esac

case "$stage" in
  hot-boot|zfs-hot)
    [ -w /dev/kvm ] || { echo "/dev/kvm is not usable by this runner" >&2; exit 1; }
    exec nix build --no-link -L ".#vm-$stage"
    ;;
esac

[ -w /dev/kvm ] || { echo "/dev/kvm is not usable by this runner" >&2; exit 1; }
tools=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#qemu_kvm nixpkgs#swtpm nixpkgs#openssh nixpkgs#openssl)
for path in $tools; do PATH="$path/bin:$PATH"; done
firmware=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#OVMFFull.fd)
export OVMF_CODE="$firmware/FV/OVMF_CODE.fd" OVMF_VARS="$firmware/FV/OVMF_VARS.fd"

if [ "$stage" = fail-pool-absent ]; then
  exec env FLAKE=. test/failure-injection-test.sh pool-absent
fi
image=$(nix build --no-link --print-out-paths .#image -L)
raw=$(find -L "$image" -name '*.raw' | head -1)
test -n "$raw"
case "$stage" in
  boot)
    nix build --no-link .#checks.x86_64-linux.demo-closure-budget -L
    test/seal-3boot-test.sh "$raw"
    test/seal-3boot-test.sh "$raw" --tamper
    ;;
  soak)
    FLAKE=. test/upgrade-soak-test.sh "$raw"
    ;;
  fail-power-cut) test/failure-injection-test.sh power-cut-mid-write "$raw" --pass nixnas-demo ;;
  fail-no-tpm) test/failure-injection-test.sh no-tpm "$raw" --pass nixnas-demo ;;
  *) echo "unknown stage $stage" >&2; exit 2 ;;
esac
