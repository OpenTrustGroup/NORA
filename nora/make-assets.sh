#!/bin/bash
# Copyright 2026 Open Trust Group. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Make NORA's release assets, the binary parts of the build that are not
# kept in git, from where their makers publish them. Nothing comes from
# another product's release. Run in a NORA checkout after `jiri update`:
#
#   nora/make-assets.sh OUT_DIR [--linaro FILE] [--arm-gnu FILE]
#                       [--fidl-modern DIR]
#
# The checkout's line (nora/line.sh) chooses what is made: NORA's assets,
# or NORA-dev's, whose buildtools nora/buildtools-dev.ensure pins and which
# add the modern toolchains and build aarch64 Linux with Arm's GNU
# toolchain instead of Linaro's. OUT_DIR gets the tarballs and their list,
# ASSETS.sha256 or ASSETS-dev.sha256; publish them as a release of the NORA
# repository and copy the list over nora/'s (setting ASSETS_RELEASE). Each
# tarball unpacks at the checkout's root, which nora/fetch-assets.sh does:
#
#   nora-zircon-toolchains-linux-x64.tar.xz
#       zircon/prebuilt/: the toolchains zircon/prebuilt/zircon.versions
#       pins, from Fuchsia's storage (zircon/scripts/download-prebuilt).
#   nora-buildtools-linux-x64.tar.xz
#       buildtools/linux-x64/: clang, gn, ninja, go, godepfile and the host
#       sysroot nora/buildtools.ensure pins (NORA-dev:
#       nora/buildtools-dev.ensure), from CIPD.
#   nora-gcc-linaro-7.5.0-2019.12.tar.xz (NORA)
#       prebuilts/gcc-linaro-7.5.0-2019.12/: Linaro's GCC 7.5-2019.12 for
#       aarch64 Linux, which builds linux. Linaro no longer serves its old
#       releases; the file is checked against its SHA-256 (LINARO_SHA256),
#       from --linaro, or else from a mirror (LINARO_URL).
#   nora-arm-gnu-toolchain-12.2.rel1.tar.xz (NORA-dev)
#       prebuilts/arm-gnu-toolchain-12.2.rel1/: the Arm GNU Toolchain
#       12.2.rel1 for aarch64 Linux (GCC 12.2, glibc 2.36), which builds
#       linux, its root file system, the guest's binaries and TF-A
#       (.prebuilts_config: ARM_GNU_AARCH64_TOOLCHAIN_HOME). From Arm's
#       downloads (ARM_GNU_URL) or --arm-gnu, checked against the SHA-256
#       Arm publishes (ARM_GNU_SHA256).
#   nora-bazel.tar.xz
#       out/nora-bazel/: bazel 4.0.0 from bazel's releases, and the
#       repository cache of what the REE and host workspaces download, each
#       file pinned by its SHA-256 in the workspaces' rules.
#   nora-qemu-subprojects.tar.xz
#       third_party/qemu/subprojects/: the subprojects QEMU's meson wraps
#       pin, from their git repositories at the pinned revisions.
#   nora-modern-linux-x64.tar.xz (NORA-dev)
#       buildtools/.modern/: the Rust, clang, Go and GN toolchains
#       buildtools/modern.ensure pins, from CIPD, which nebula-dev's
#       modern Rust crates and FIDL bindings build with; and
#       buildtools/fidl-modern/: fidlc, fidlgen_hlcpp and fidlgen_rust,
#       built from Fuchsia's F6 (they have no CIPD package), from
#       --fidl-modern DIR or else the checkout's buildtools/fidl-modern/.
#       Links in buildtools/linux-x64/ name them where the GN files look.
#
# The bazel workspaces refer to the build's outputs, so run this in a
# checkout nora/build.sh has built (with the previous assets, or with
# ones made by hand); the other assets need only the sources.
#
# The tarballs are packed deterministically: making them again from the
# same pins gives the same files.

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/nora/line.sh"
ENSURE="$ROOT/nora/buildtools$NORA_LINE_SUFFIX.ensure"
LINARO_NAME=gcc-linaro-7.5.0-2019.12-x86_64_aarch64-linux-gnu.tar.xz
LINARO_SHA256=3b6465fb91564b54bbdf9578b4cc3aa198dd363f7a43820eab06ea2932c8e0bf
LINARO_URL="https://huggingface.co/csukuangfj/sherpa-ncnn-toolchains/resolve/main/$LINARO_NAME"
ARM_GNU_NAME=arm-gnu-toolchain-12.2.rel1-x86_64-aarch64-none-linux-gnu.tar.xz
ARM_GNU_SHA256=6e8112dce0d4334d93bd3193815f16abe6a2dd5e7872697987a0b12308f876a4
ARM_GNU_URL="https://developer.arm.com/-/media/Files/downloads/gnu/12.2.rel1/binrel/$ARM_GNU_NAME"
BAZEL_VERSION=4.0.0
BAZEL_SHA256=7bee349a626281fc8b8d04a7a0b0358492712377400ab12533aeb39c2eb2b901
QEMU_SUBPROJECTS="berkeley-softfloat-3 berkeley-testfloat-3 dtc keycodemapdb"

[ $# -ge 1 ] || { echo "usage: $0 OUT_DIR [--linaro FILE] [--arm-gnu FILE] [--fidl-modern DIR]" >&2; exit 1; }
OUT=$(realpath -m "$1"); shift
LINARO_FILE=
ARM_GNU_FILE=
FIDL_MODERN="$ROOT/buildtools/fidl-modern"
while [ $# -gt 0 ]; do
  case $1 in
    --linaro) LINARO_FILE=$(realpath "$2"); shift 2 ;;
    --arm-gnu) ARM_GNU_FILE=$(realpath "$2"); shift 2 ;;
    --fidl-modern) FIDL_MODERN=$(realpath "$2"); shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done
mkdir -p "$OUT"
W=$(mktemp -d "$OUT/.work.XXXXXX")
trap 'rm -rf "$W"' EXIT

# pack NAME DIR PATH...: a tarball of PATH... under DIR, the same bytes for
# the same files
pack() {
  local name=$1 dir=$2; shift 2
  echo "packing $name"
  tar -C "$dir" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
      --format=gnu -cf - "$@" | xz -T1 -6 > "$OUT/$name"
}

# Zircon's toolchains: download-prebuilt fills zircon/prebuilt/downloads
# from storage.googleapis.com/fuchsia, as the pins in zircon.versions say.
echo "== zircon toolchains"
mkdir -p "$W/z/zircon/scripts" "$W/z/zircon/prebuilt"
cp "$ROOT/zircon/scripts/download-prebuilt" "$W/z/zircon/scripts/"
cp "$ROOT/zircon/prebuilt/zircon.ensure" "$ROOT/zircon/prebuilt/zircon.versions" \
   "$W/z/zircon/prebuilt/"
"$W/z/zircon/scripts/download-prebuilt" > "$W/z.log" 2>&1 ||
  { tail -20 "$W/z.log" >&2; exit 1; }
rm -f "$W"/z/zircon/prebuilt/downloads/*.zip
# config.mk names the script that wrote it by its path: make it the path
# in a checkout.
sed -i '1s|^# Generated by .*download-prebuilt|# Generated by scripts/download-prebuilt|' \
  "$W/z/zircon/prebuilt/config.mk"
pack nora-zircon-toolchains-linux-x64.tar.xz "$W/z" \
  zircon/prebuilt/config.mk zircon/prebuilt/downloads

# buildtools from CIPD, with the client buildtools/cipd fetches: exported,
# as CIPD makes a tree to repackage: files, without .cipd/, where ensure
# numbers the package directories differently from run to run (and
# links some tools to them).
echo "== buildtools"
mkdir -p "$W/b/buildtools"
"$ROOT/buildtools/cipd" export -ensure-file "$ENSURE" \
  -root "$W/b/buildtools/linux-x64" -log-level warning
# The Fuchsia build puts clang.stamp's first line into every compile line,
# so that a new clang rebuilds everything: the clang pin.
sed -n 's|^fuchsia/clang/${platform} git_revision:||p' "$ENSURE" \
  > "$W/b/buildtools/linux-x64/clang.stamp"
[ -s "$W/b/buildtools/linux-x64/clang.stamp" ]
pack nora-buildtools-linux-x64.tar.xz "$W/b" buildtools/linux-x64

# The modern toolchains from CIPD, in a root of their own (cipd owns its
# root and deletes what its ensure file does not name), and the F6 FIDL
# tools; linux-x64/ links to them as buildtools/update.sh does. NORA-dev's
# only.
if [ "$NORA_LINE" = NORA-dev ]; then
  echo "== modern toolchains"
  M="$W/m/buildtools"
  mkdir -p "$M/linux-x64" "$M/fidl-modern"
  "$ROOT/buildtools/cipd" ensure -ensure-file "$ROOT/buildtools/modern.ensure" \
    -root "$M/.modern" -log-level warning
  rm -rf "$M/.modern/.cipd"
  for t in fidlc fidlgen_hlcpp fidlgen_rust; do
    [ -x "$FIDL_MODERN/$t" ] || { echo "error: no $FIDL_MODERN/$t (--fidl-modern)" >&2; exit 1; }
    cp "$FIDL_MODERN/$t" "$M/fidl-modern/"
  done
  for t in rust-modern clang-modern go-modern; do
    ln -s "../.modern/$t" "$M/linux-x64/$t"
  done
  ln -s ../fidl-modern "$M/linux-x64/fidl-modern"
  pack nora-modern-linux-x64.tar.xz "$W/m" buildtools/.modern buildtools/fidl-modern \
    buildtools/linux-x64
fi

# The aarch64 Linux GCC, renamed to the directory the build expects:
# Linaro's on NORA, Arm's on NORA-dev.
if [ "$NORA_LINE" = NORA ]; then
  echo "== gcc-linaro"
  if [ -z "$LINARO_FILE" ]; then
    LINARO_FILE="$W/$LINARO_NAME"
    curl -fL -o "$LINARO_FILE" "$LINARO_URL"
  fi
  echo "$LINARO_SHA256  $LINARO_FILE" | sha256sum -c --quiet
  mkdir -p "$W/l/prebuilts"
  tar -xJf "$LINARO_FILE" -C "$W/l/prebuilts"
  mv "$W/l/prebuilts/${LINARO_NAME%.tar.xz}" "$W/l/prebuilts/gcc-linaro-7.5.0-2019.12"
  pack nora-gcc-linaro-7.5.0-2019.12.tar.xz "$W/l" prebuilts/gcc-linaro-7.5.0-2019.12
else
  echo "== arm-gnu-toolchain"
  if [ -z "$ARM_GNU_FILE" ]; then
    ARM_GNU_FILE="$W/$ARM_GNU_NAME"
    curl -fL -o "$ARM_GNU_FILE" "$ARM_GNU_URL"
  fi
  echo "$ARM_GNU_SHA256  $ARM_GNU_FILE" | sha256sum -c --quiet
  mkdir -p "$W/a/prebuilts"
  tar -xJf "$ARM_GNU_FILE" -C "$W/a/prebuilts"
  mv "$W/a/prebuilts/${ARM_GNU_NAME%.tar.xz}" "$W/a/prebuilts/arm-gnu-toolchain-12.2.rel1"
  pack nora-arm-gnu-toolchain-12.2.rel1.tar.xz "$W/a" prebuilts/arm-gnu-toolchain-12.2.rel1
fi

# bazel and its repository cache: analysing the targets nora/build.sh
# builds, in fresh output bases with an empty cache, downloads every
# archive the workspaces pin. (No bazel-* links: the workspaces' own point
# at the checkout's build.)
echo "== bazel"
B="$W/bz/out/nora-bazel"
mkdir -p "$B/bazelisk/bin/bazelbuild"
curl -fL -o "$B/bazelisk/bin/bazelbuild/bazel-$BAZEL_VERSION-linux-x86_64" \
  "https://releases.bazel.build/$BAZEL_VERSION/release/bazel-$BAZEL_VERSION-linux-x86_64"
echo "$BAZEL_SHA256  $B/bazelisk/bin/bazelbuild/bazel-$BAZEL_VERSION-linux-x86_64" |
  sha256sum -c --quiet
chmod 755 "$B/bazelisk/bin/bazelbuild/bazel-$BAZEL_VERSION-linux-x86_64"
# The subshell's status is taken after it ends, not with `( ... ) || ...`:
# bash ignores set -e in a command whose status is tested, everywhere
# inside it, and a failed analysis would then leave an incomplete cache.
set +e
(
  set -e +u
  cd "$ROOT"
  unset FUCHSIA_DIR FUCHSIA_CONFIG FUCHSIA_OUT_DIR FUCHSIA_BUILD_DIR
  source scripts/env.sh >/dev/null 2>&1
  source scripts/devshell/lib/vars.sh
  source buildtools/vars.sh
  fx-config-read
  FUCHSIA_DIR="$ROOT" source build/bazel_symlink.sh
  python3 nora/qemu/adapt-bazel.py "$ROOT"
  export BAZELISK_HOME="$B/bazelisk"
  for ws in ree host; do
    case $ws in
      ree) targets=(--config=linux_6.6 //:linux-image-6.6 //:linux-rootfs) ;;
      host) targets=(//:qemu //:soc_term) ;;
    esac
    (cd "bazel/$ws" &&
     bazelisk --output_base="$W/ob-$ws" build --nobuild --symlink_prefix=/ \
       --repository_cache="$B/repos" "${targets[@]}" &&
     bazelisk --output_base="$W/ob-$ws" shutdown)
  done
) > "$W/bazel.log" 2>&1
status=$?
set -e
[ $status = 0 ] || { tail -20 "$W/bazel.log" >&2; exit 1; }
pack nora-bazel.tar.xz "$W/bz" out/nora-bazel

# QEMU's subprojects, as `meson subprojects download` makes them: each wrap's
# repository at its revision, with the wrap's patch directory over it.
echo "== qemu subprojects"
S="$W/q/third_party/qemu/subprojects"
mkdir -p "$S"
for s in $QEMU_SUBPROJECTS; do
  wrap="$ROOT/third_party/qemu/subprojects/$s.wrap"
  url=$(sed -n 's/^url *= *//p' "$wrap")
  rev=$(sed -n 's/^revision *= *//p' "$wrap")
  patch=$(sed -n 's/^patch_directory *= *//p' "$wrap")
  git init -q "$S/$s"
  git -C "$S/$s" fetch -q --depth 1 "$url" "$rev"
  git -C "$S/$s" checkout -q FETCH_HEAD
  rm -rf "$S/$s/.git"
  if [ -n "$patch" ]; then
    cp -r "$ROOT/third_party/qemu/subprojects/packagefiles/$patch/." "$S/$s/"
  fi
  sha256sum < "$wrap" | cut -c1-64 > "$S/$s/.meson-subproject-wrap-hash.txt"
done
pack nora-qemu-subprojects.tar.xz "$W/q" third_party/qemu/subprojects

LIST="$OUT/ASSETS$NORA_LINE_SUFFIX.sha256"
(cd "$OUT" && sha256sum nora-*.tar.xz) > "$LIST"
echo "$NORA_LINE assets in $OUT:"
cat "$LIST"
