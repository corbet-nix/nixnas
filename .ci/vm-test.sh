#!/usr/bin/env bash
# The nixnas VM tests, run by Forgejo jobs on a runner of the label `linux` (srv): no root, no
# hosted runner. QEMU runs under KVM (/dev/kvm is world-usable on srv); qemu, swtpm, OpenSSH and the
# Secure-Boot OVMF firmware come from the flake's own nixpkgs input, so the test needs nothing
# installed on the host.
#
#   boot    build the demo image, then boot it in QEMU + OVMF + swtpm: enroll, seal, initrd unseal,
#           and the fail-closed --tamper proof (test/seal-3boot-test.sh)
#   matrix  eval-only proof of the operator-persona variants (test/matrix-eval-test.sh)
#   soak    N generation cycles, UKI pruning, store-growth table (test/upgrade-soak-test.sh)
#
# Tests that need root (loop devices, cryptsetup, mount, zpool: hot-boot, zfs-hot and the
# failure-injection runs) are not ported: a runner account has none of that.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
stage=${1:?usage: vm-test.sh boot|matrix|soak}

for f in test/*.sh; do bash -n "$f"; done

if [ "$stage" = matrix ]; then
  FLAKE=. exec test/matrix-eval-test.sh
fi

[ -w /dev/kvm ] || { echo "/dev/kvm is not usable by this runner" >&2; exit 1; }
tools=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#qemu_kvm nixpkgs#swtpm nixpkgs#openssh nixpkgs#openssl)
for path in $tools; do PATH="$path/bin:$PATH"; done
firmware=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#OVMFFull.fd)
export OVMF_CODE="$firmware/FV/OVMF_CODE.fd" OVMF_VARS="$firmware/FV/OVMF_VARS.fd"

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
  *) echo "unknown stage $stage" >&2; exit 2 ;;
esac
