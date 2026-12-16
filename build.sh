#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0
#
# Build the kernel for one Tensor SoC and package it as a flashable
# AnyKernel3 zip.
#
#   ./build.sh [gs201|zuma|zumapro]    (default: zuma)
#
# Output: out/<target>/ (build tree) and out/dist/*.zip
#
# Every input is pinned and verified:
#  - Toolchain: toolchains/gcc-14.2.0-nolibc, the kernel.org crosstool build.
#  - AnyKernel3: osm0sis/AnyKernel3 at a fixed commit.
#  - busybox and magiskboot: the arm64 builds from the official Magisk APK,
#    checked by SHA-256. This kernel is built without CONFIG_COMPAT, so it
#    can't run the 32-bit ARM tools that AnyKernel3 ships.

set -euo pipefail

TARGET="${1:-zuma}"
case "$TARGET" in
gs201)
	KERNEL_STRING="Sultan Kernel for the Pixel 7 Series (7, 7 Pro, 7a)"
	DEVICES=(panther cheetah lynx "")
	;;
zuma)
	KERNEL_STRING="Sultan Kernel for the Pixel 8 Series (8, 8 Pro)"
	DEVICES=(shiba husky "" "")
	;;
zumapro)
	KERNEL_STRING="Sultan Kernel for the Pixel 9 Series (9, 9 Pro, 9 Pro XL, 9 Pro Fold)"
	DEVICES=(tokay caiman komodo comet)
	;;
*)
	echo "usage: $0 [gs201|zuma|zumapro]" >&2
	exit 1
	;;
esac

AK3_REPO=https://github.com/osm0sis/AnyKernel3
AK3_COMMIT=dca9dc370838d919d56c1f59ec78b27a14a72c68

MAGISK_VER=v30.7
MAGISK_URL=https://github.com/topjohnwu/Magisk/releases/download/$MAGISK_VER/Magisk-$MAGISK_VER.apk
MAGISK_SHA256=e0d32d2123532860f97123d927b1bb86c4e08e6fd8a48bfc6b5bee0afae9ebd5
BUSYBOX_SHA256=4d60ab3f5a59ebb2ca863f2f514e6924401b581e9b64f602665c008177626651
MAGISKBOOT_SHA256=d7440e2cd89899426e809554bf793baef9804ccbe5a52ce34a8b6242725d3c77

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$ROOT/out/$TARGET"
CACHE="$ROOT/out/cache"
DIST="$ROOT/out/dist"

export ARCH=arm64
export PATH="$ROOT/toolchains/gcc-14.2.0-nolibc/aarch64-linux/bin:$PATH"
MAKE=(make -C "$ROOT" O="$OUT" CROSS_COMPILE=aarch64-linux- -j"$(nproc)")

# Stock Google 6.1.145 GKI version strings. An empty .scmversion stops
# setlocalversion from appending the git "+" dirty suffix to uname -r.
# USER/HOST/TIMESTAMP make /proc/version read like the shipped build.
: >"$ROOT/.scmversion"
export KBUILD_BUILD_USER="build-user"
export KBUILD_BUILD_HOST="build-host"
export KBUILD_BUILD_TIMESTAMP="Fri Jan  9 16:33:46 UTC 2026"

"${MAKE[@]}" "${TARGET}_defconfig"
"${MAKE[@]}"

mkdir -p "$CACHE" "$DIST"

# Pinned AnyKernel3
AK3="$CACHE/AnyKernel3-$AK3_COMMIT"
if [ ! -d "$AK3" ]; then
	rm -rf "$AK3.tmp"
	git clone -q "$AK3_REPO" "$AK3.tmp"
	git -C "$AK3.tmp" checkout -q "$AK3_COMMIT"
	mv "$AK3.tmp" "$AK3"
fi

# Official Magisk APK, for its arm64 busybox and magiskboot
APK="$CACHE/Magisk-$MAGISK_VER.apk"
if [ ! -f "$APK" ]; then
	curl -fsSL -o "$APK.tmp" "$MAGISK_URL"
	mv "$APK.tmp" "$APK"
fi
echo "$MAGISK_SHA256  $APK" | sha256sum -c --quiet -

STAGE="$OUT/anykernel"
rm -rf "$STAGE"
mkdir -p "$STAGE"
git -C "$AK3" archive "$AK3_COMMIT" | tar -x -C "$STAGE"
# Drop repo metadata and the sample modules/patch/ramdisk placeholders; this
# package only replaces the kernel and the dtb.
rm -rf "$STAGE/.github" "$STAGE/modules" "$STAGE/patch" "$STAGE/ramdisk"

unzip -p "$APK" lib/arm64-v8a/libbusybox.so >"$STAGE/tools/busybox"
unzip -p "$APK" lib/arm64-v8a/libmagiskboot.so >"$STAGE/tools/magiskboot"
(
	cd "$STAGE/tools"
	printf '%s  busybox\n%s  magiskboot\n' "$BUSYBOX_SHA256" "$MAGISKBOOT_SHA256" |
		sha256sum -c --quiet -
)
chmod 755 "$STAGE/tools/busybox" "$STAGE/tools/magiskboot"

sed -e "s|@KERNEL_STRING@|$KERNEL_STRING|" \
    -e "s|@DEVICE1@|${DEVICES[0]}|" \
    -e "s|@DEVICE2@|${DEVICES[1]}|" \
    -e "s|@DEVICE3@|${DEVICES[2]}|" \
    -e "s|@DEVICE4@|${DEVICES[3]}|" \
    "$ROOT/anykernel/anykernel.sh.in" >"$STAGE/anykernel.sh"

cp "$OUT/arch/arm64/boot/Image.lz4" "$STAGE/"
cat "$OUT/google-devices/$TARGET/dts/"*.dtb >"$STAGE/dtb"

ZIP="$DIST/Sultan-KSUN-SUSFS-$TARGET-$(git -C "$ROOT" rev-parse --short=12 HEAD).zip"
rm -f "$ZIP"
(cd "$STAGE" && zip -qr9 "$ZIP" .)
sha256sum "$ZIP"
