#!/bin/bash
# Copyright 2026 Open Trust Group. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Build what `fx run-venus` boots in QEMU: the hypervisor image (venus-hee) on
# zircon built from source, linux 6.6 and its root file system, TF-A, and QEMU
# itself. NORA has no TEE: TF-A is built without one (--tee none). No
# network: bazel and what its workspaces download come from the release
# assets (out/nora-bazel/).
#
#   nora/build.sh [--ci | --ci-mt8668]
#
# The image's packages are garnet's with NORA's over them
# (nora/product/default): NORA's package, garnet/packages/nora, on zircon's
# venus-hee, which has no user pager, as Nebula's. With --ci, the test image,
# as nebula-dev's: zircon's venus-ci, venus-hee with the user pager, and
# garnet/packages/nora_ci, NORA's package with the OTG packages of garnet's
# venus-ci, whose guest manager takes the CI configuration and starts no
# SOS; fx ci-run --suite venus_all runs its tests. --ci also builds the
# release boot images (bootdata-combo-qemu-virt-rel), which the MT8668
# board's CI image is packed from with the debug ones
# (build/nebula/make-gz-ci.sh).
#
# --ci-mt8668 is --ci with the MT8668 board's drivers too
# (garnet/packages/nora_ci_mt8668: nora_ci and nora_mt8668), as venus-ci
# has them beside QEMU's: the test image for the board, where without the
# watchdog's driver the SoC resets. The board driver needs a zircon with
# lib/devicetree, which NORA's does not have.
#
# venus_all also boots venus-hee, the default image, for its venus-hee
# tests, from out/venus-hee.config, which a default build writes. Build the
# default image first, then --ci: the last build is the one .config and
# out/arm64 name, which the other tests boot.
#
# Then, in a shell that sourced scripts/env.sh:  fx run-venus -z -9 -d
# (and -x in tmux: the serial consoles open as tmux windows).
set -eo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
PACKAGE=garnet/packages/nora; PROJECT=venus-hee
BOOTFS='"//build/bootfs:bootdata-combo-qemu-virt"'
case "${1:-}" in
  "") ;;
  --ci) PACKAGE=garnet/packages/nora_ci; PROJECT=venus-ci
        BOOTFS="$BOOTFS, \"//build/bootfs:bootdata-combo-qemu-virt-rel\"" ;;
  --ci-mt8668) PACKAGE=garnet/packages/nora_ci_mt8668; PROJECT=venus-ci
        BOOTFS="$BOOTFS, \"//build/bootfs:bootdata-combo-qemu-virt-rel\"" ;;
  *) echo "usage: $0 [--ci | --ci-mt8668]" >&2; exit 1 ;;
esac
# A jiri checkout of manifest/NORA (README.md), with garnet and zircon's
# source among its projects.
for d in garnet zircon; do
  [ -d "$d" ] || { echo "error: no $d/ here: check NORA out with jiri (README.md)" >&2; exit 1; }
done

# GN looks for a BUILD.gn that is not in its place in one secondary tree,
# which the build's dotfile names (build/secondary/). NORA's builds run GN
# with a copy of that dotfile naming nora/gn-stubs/ instead, which holds
# stubs for what a GN file refers to and NORA does not carry (the nebula
# SDK); gn-stubs/third_party leads back to build/secondary/third_party.
# The copy is written for each build, so that it follows the build's.
mkdir -p out/nora
sed 's|^secondary_source = .*|secondary_source = "//nora/gn-stubs/"|' \
  build/gn/dotfile.gn > out/nora/dotfile.gn
grep -qx 'secondary_source = "//nora/gn-stubs/"' out/nora/dotfile.gn ||
  { echo "error: build/gn/dotfile.gn names no secondary_source" >&2; exit 1; }

source scripts/env.sh
bash nora/build-zircon.sh "$PROJECT"

# The QEMU board's package set: garnet's packages with NORA's over them,
# less trim.txt's, resolved from NORA's package, and for both images their
# boot images (bootdata-combo-qemu-virt, and -rel for --ci), nothing else of
# //build/bootfs. An import or a package GN cannot find stops the build
# here, naming it.
P="$ROOT/out/nora/pkgroot"; Q="$ROOT/out/nora/packages"
rm -rf "$P" "$Q"; mkdir -p "$P/garnet" "$Q"
cp -r garnet/packages "$P/garnet/"
cp -r nora/product/default/buildroot_packages/. "$P/"
python3 nora/trim-packages.py "$P" "$ROOT/out/nora/trimmed"
python2 nora/product-packages.py --root "$P" --package "$PACKAGE" --out "$Q/nora"
echo "{ \"labels\": [ $BOOTFS ] }" > "$Q/bootfs"
# `fx set-venus $PROJECT`, with these package files in place of the
# project's own: set-venus's `gn gen` loads every package of
# garnet/packages/$PROJECT and build/packages/bootfs, and with them sources
# NORA does not publish. The same args.gn and .config otherwise (VENUS_TEE:
# set-venus's --tee; none by default, as NORA has no TEE).
# zircon_nora: Rust code calls this zircon, whose binary interface is not in
# every detail Nebula's (build/otg/config.gni).
d=out/$PROJECT/arm64
mkdir -p "$d"; rm -rf out/arm64; ln -s "$ROOT/$d" out/arm64
{
  echo 'target_cpu = "arm64"'
  echo "zircon_project = \"$PROJECT\""
  echo 'bootfs_packages = true'
  echo 'with_syzkaller = 0'
  echo 'nebula_tee_services = false'
  echo 'zircon_nebula_api = true'
  echo 'bootfs_cmdline_vendor = "//vendor/otg"'
  echo 'zircon_nora = true'
  if [ -n "${CCACHE_DIR:-}" ] && [ -d "$CCACHE_DIR" ]; then echo 'use_ccache = true'; fi
  echo 'fuchsia_packages = [ "out/nora/packages/nora", "out/nora/packages/bootfs" ]'
} > "$d/args.gn"
buildtools/gn gen "$d" --root=. --dotfile="$ROOT/out/nora/dotfile.gn" --check
# The checkout's .config names out/arm64, the image last built; a second
# one, out/<project>.config, names this project's own, as nebula's CI
# writes with `fx --config out/venus-hee.config set-venus venus-hee`:
# venus_all boots venus-hee from it while .config is venus-ci's.
(source scripts/devshell/lib/vars.sh && zircon_project=$PROJECT variant= &&
 fx-config-write out/arm64 "" linux_6.6 2.10 "${VENUS_TEE:-none}" 0 &&
 FUCHSIA_CONFIG="$ROOT/out/$PROJECT.config" &&
 fx-config-write "$d" "" linux_6.6 2.10 "${VENUS_TEE:-none}" 0)
# bazel for the REE, set up before the GN build: on venus-ci the GN build
# takes REE outputs (below).
source scripts/devshell/lib/vars.sh
source buildtools/vars.sh
fx-config-read
FUCHSIA_DIR="$ROOT" source build/bazel_symlink.sh
python3 nora/qemu/adapt-bazel.py "$ROOT"

# bazel itself and every file its workspaces download, from the assets
B="$ROOT/out/nora-bazel"
export BAZELISK_HOME="$B/bazelisk"
CACHE=(--repository_cache="$B/repos")
# no bazel server left behind
trap '(cd bazel/ree && bazelisk shutdown) 2>/dev/null; (cd bazel/host && bazelisk shutdown) 2>/dev/null' EXIT

# the version string the REE carries, written where `fx bazel-ree` writes it
(cd third_party/ree-trusty && cat > version.bzl <<EOF2
"""Nebula Version Bazel Helper"""

NEBULA_VERSION_STR = "\"$(git describe --always --tags)\""

# The following provides "NEBULA_VERSION_STR" to genrule
def _nebula_version_str_impl(ctx):
  return [
    platform_common.TemplateVariableInfo({
      "NEBULA_VERSION_STR": NEBULA_VERSION_STR
    })
  ]

nebula_version_str = rule(
  implementation = _nebula_version_str_impl,
)
EOF2
)

# REE: linux 6.6 and the root file system (what `fx bazel-ree` builds for
# QEMU, with its toolchain settings)
CLANG_TOOLCHAIN_PREFIX="${BUILDTOOLS_CLANG_DIR}/bin"
# The aarch64 Linux GCC's triple, which its tools and sysroot are named
# by: aarch64-linux-gnu for NORA's Linaro GCC, aarch64-none-linux-gnu for
# NORA-dev's Arm GNU Toolchain (nora/make-assets.sh).
GCC_TOOLCHAIN_TRIPLE="$("${LINARO_AARCH64_CROSS_COMPILE}gcc" -dumpmachine)"
GCC_TOOLCHAIN_PREFIX="${LINARO_AARCH64_TOOLCHAIN_HOME}/bin"
GCC_TOOLCHAIN_SYSROOT="${LINARO_AARCH64_TOOLCHAIN_HOME}/${GCC_TOOLCHAIN_TRIPLE}/libc"
# bazel_ree TARGET...: build the REE's TARGETs with these settings
bazel_ree() {
  (cd bazel/ree && bazelisk build "${CACHE[@]}" --config=linux_6.6 "$@" \
     --action_env=CLANG_TOOLCHAIN_PREFIX="$CLANG_TOOLCHAIN_PREFIX" \
     --action_env=CLANG_TOOLCHAIN_SYSROOT="$GCC_TOOLCHAIN_SYSROOT" \
     --action_env=GCC_TOOLCHAIN_PREFIX="$GCC_TOOLCHAIN_PREFIX" \
     --action_env=GCC_TOOLCHAIN_SYSROOT="$GCC_TOOLCHAIN_SYSROOT" \
     --action_env=GCC_TOOLCHAIN_TRIPLE="$GCC_TOOLCHAIN_TRIPLE" \
     --action_env=CCACHE_DIR="$CCACHE_DIR" \
     --action_env=TEE_SPD="$TEE_SPD")
}

# OTG: venus-ci's guest test disk carries the REE kernel for crosvm's user
# VM and the busybox of its initramfs, which the GN build copies in.
# Neither needs anything from the GN build (the REE root file system
# does), so build them first, as fx full-build does on nebula-dev's
# venus-ci.
if [ "$PROJECT" = venus-ci ]; then
  bazel_ree //:linux-image-6.6 //:generate-cpio-rootfs
  ln -sfn "$BAZEL_REE_OUT/linux" out/build-linux
fi

# The combo images' rules do not list the boot shim as an input: rebuild
# them each time, so that a changed shim reaches them.
rm -f "$d"/bootdata-combo-qemu-virt*.bin
fx build

bazel_ree //:linux-image-6.6 //:linux-rootfs
mkdir -p out/arm64/linux
ln -sf "$BAZEL_REE_OUT/linux/arch/arm64/boot/Image" out/arm64/linux/Image
ln -sfn "$BAZEL_REE_OUT/linux" out/build-linux
ln -sfn "$BAZEL_REE_OUT/rootfs" out/build-linux-rootfs

# QEMU with Nebula's machine options, and its serial terminal
(cd bazel/host && bazelisk build "${CACHE[@]}" //:qemu //:soc_term)

fx build-atf
echo "built; to run:  source scripts/env.sh && fx run-venus -z -9 -d"
if [ "$PROJECT" = venus-ci ] && [ ! -f out/venus-hee.config ]; then
  echo "note: no out/venus-hee.config: venus_all's venus-hee tests need the" \
       "default image; run nora/build.sh, then nora/build.sh --ci again" >&2
fi
