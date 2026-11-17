#!/bin/bash
set -Eeuo pipefail

# ============================================================
# KERNEL BUILD CONFIGURATION
# ============================================================

KERNEL_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$KERNEL_DIR"

CLANG="neutron"
TC_DIR="$HOME/toolchains/$CLANG-clang"

OUT="$HOME/arrowos-v6/kernel-out"
MOD_STAGING="$KERNEL_DIR/modules_out"

# Your manually maintained flash ZIP template
FLASH_DIR="$KERNEL_DIR/AnyKernel3"

DEFCONFIG="nethunter_defconfig"
ZIP_PREFIX="NetHunter"

BUILD_USER="Ikteach"
BUILD_HOST="linux"
BUILD_VERSION="6.0"

DEVICE=""
VERSION="latest"
COMMAND="build"

# ============================================================
# ARGUMENT HANDLING
#
# ./build.sh -m ginkgo
# ./build.sh -m ginkgo -v test
# ./build.sh menu
# ./build.sh clean
# ============================================================

while [[ $# -gt 0 ]]; do
    case "$1" in
        clean)
            COMMAND="clean"
            shift
            ;;
        menu)
            COMMAND="menu"
            shift
            ;;
        -m|--model)
            [[ $# -ge 2 ]] || {
                echo "ERROR: Missing device after $1"
                exit 1
            }
            DEVICE="$2"
            shift 2
            ;;
        -v|--version)
            [[ $# -ge 2 ]] || {
                echo "ERROR: Missing version after $1"
                exit 1
            }
            VERSION="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage:"
            echo "  ./build.sh -m ginkgo"
            echo "  ./build.sh -m ginkgo -v version"
            echo "  ./build.sh menu"
            echo "  ./build.sh clean"
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1"
            exit 1
            ;;
    esac
done

# ============================================================
# CLEAN COMMAND
# ============================================================

if [[ "$COMMAND" == "clean" ]]; then
    echo "Cleaning output directory..."

    rm -rf -- "$OUT"
    rm -rf -- "$MOD_STAGING"

    echo "Clean complete."
    exit 0
fi

# ============================================================
# MENUCONFIG
# Keep your original menuconfig commands unchanged.
# ============================================================

if [[ "$COMMAND" == "menu" ]]; then
    echo "Opening menuconfig..."

    mkdir -p "$OUT"

    make O="$OUT" ARCH=arm64 LLVM=1 nethunter_defconfig
    make O="$OUT" ARCH=arm64 LLVM=1 menuconfig

    exit 0
fi

# ============================================================
# VALIDATE BUILD ARGUMENTS
# ============================================================

if [[ -z "$DEVICE" ]]; then
    echo "ERROR: Device model is required."
    echo "Example: ./build.sh -m ginkgo"
    exit 1
fi

if [[ ! "$DEVICE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "ERROR: Invalid device name: $DEVICE"
    exit 1
fi

if [[ ! "$VERSION" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "ERROR: Invalid version: $VERSION"
    exit 1
fi

# ============================================================
# TOOLCHAIN SETUP
# ============================================================

if [[ ! -d "$TC_DIR/bin" ]]; then
    echo "ERROR: Toolchain not found:"
    echo "$TC_DIR/bin"
    exit 1
fi

export PATH="$TC_DIR/bin:$PATH"
hash -r

if ! command -v clang >/dev/null 2>&1; then
    echo "ERROR: clang not found."
    exit 1
fi

echo "Using clang:"
clang --version | head -n 1

# ============================================================
# BUILD DEPENDENCIES
# ============================================================

for tool in make zip find sort uniq cp; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: Required tool not found: $tool"
        exit 1
    fi
done

# ============================================================
# MANUAL FLASH ZIP TEMPLATE CHECK
# No cloning, pulling, deleting or modifying the original.
# ============================================================

if [[ ! -d "$FLASH_DIR" ]]; then
    echo "ERROR: Manual flash ZIP directory not found:"
    echo "$FLASH_DIR"
    exit 1
fi

if [[ ! -f "$FLASH_DIR/anykernel.sh" ]]; then
    echo "ERROR: anykernel.sh not found in:"
    echo "$FLASH_DIR"
    exit 1
fi

echo
echo "Using your manual flash ZIP folder:"
echo "$FLASH_DIR"

# ============================================================
# BUILD PARAMETERS
# ============================================================

JOBS=(-j"$(nproc)")

MAKE_PARAMS=(
    O="$OUT"
    ARCH=arm64
    LLVM=1
    CLANG_PATH="$TC_DIR/bin"

    CC=clang
    CXX=clang++
    HOSTCC=clang
    HOSTCXX=clang++

    LD=ld.lld
    AR=llvm-ar
    AS=llvm-as
    NM=llvm-nm
    OBJCOPY=llvm-objcopy
    OBJDUMP=llvm-objdump
    STRIP=llvm-strip

    CROSS_COMPILE=aarch64-linux-gnu-

    KBUILD_BUILD_USER="$BUILD_USER"
    KBUILD_BUILD_HOST="$BUILD_HOST"
    KBUILD_BUILD_VERSION="$BUILD_VERSION"
)

export USE_CCACHE=0

# ============================================================
# ZIP FILENAMES
# ============================================================

TIMESTAMP="$(date '+%Y%m%d-%H%M')"

ZIPNAME="${ZIP_PREFIX}-${DEVICE}-${BUILD_USER}-${VERSION}-${TIMESTAMP}.zip"
MZIPNAME="${ZIP_PREFIX}-Modules-${DEVICE}-${BUILD_USER}-${VERSION}-${TIMESTAMP}.zip"

KERNEL_ZIP="$KERNEL_DIR/$ZIPNAME"
MODULE_ZIP="$KERNEL_DIR/$MZIPNAME"

if [[ -e "$KERNEL_ZIP" || -e "$MODULE_ZIP" ]]; then
    echo "ERROR: ZIP output already exists."
    exit 1
fi

# ============================================================
# BUILD DIRECTORY SETUP
# Preserve an existing menuconfig .config.
# ============================================================

mkdir -p "$OUT"

if [[ ! -s "$OUT/.config" ]]; then
    echo "Generating $DEFCONFIG..."
    make "${MAKE_PARAMS[@]}" "$DEFCONFIG"
else
    echo "Preserving existing configuration:"
    echo "$OUT/.config"
fi

SECONDS=0

# ============================================================
# BUILD KERNEL
# ============================================================

echo
echo "============================================================"
echo "Building kernel for: $DEVICE"
echo "DEFCONFIG: $DEFCONFIG"
echo "============================================================"

make "${JOBS[@]}" "${MAKE_PARAMS[@]}"

echo
echo "Building Image.gz-dtb and dtbo.img..."

# Do not hide build failures.
make "${JOBS[@]}" "${MAKE_PARAMS[@]}" Image.gz-dtb dtbo.img

# ============================================================
# VERIFY KERNEL OUTPUTS
# ============================================================

IMAGE="$OUT/arch/arm64/boot/Image"
IMAGE_GZ="$OUT/arch/arm64/boot/Image.gz-dtb"
DTBO="$OUT/arch/arm64/boot/dtbo.img"

echo
echo "Checking kernel outputs..."

for file in "$IMAGE" "$IMAGE_GZ" "$DTBO"; do
    if [[ ! -s "$file" ]]; then
        echo "ERROR: Missing or empty output:"
        echo "$file"
        exit 1
    fi

    ls -lh "$file"
done

# ============================================================
# BUILD MODULES
# ============================================================

echo
echo "============================================================"
echo "Building modules..."
echo "============================================================"

make "${JOBS[@]}" "${MAKE_PARAMS[@]}" modules

# Recreate only the dedicated module staging directory.
rm -rf -- "$MOD_STAGING"
mkdir -p "$MOD_STAGING"

make "${JOBS[@]}" "${MAKE_PARAMS[@]}" \
    modules_install \
    INSTALL_MOD_PATH="$MOD_STAGING"

# ============================================================
# VERIFY MODULES
# ============================================================

MODULE_COUNT="$(find "$MOD_STAGING" -type f -name '*.ko' | wc -l)"

if [[ "$MODULE_COUNT" -eq 0 ]]; then
    echo "ERROR: No kernel modules found."
    exit 1
fi

echo "Modules found: $MODULE_COUNT"

# The original modules ZIP layout is flat.
# Detect collisions rather than silently overwriting modules.
DUPLICATES="$(
    find "$MOD_STAGING" -type f -name '*.ko' -printf '%f\n' |
    sort |
    uniq -d
)"

if [[ -n "$DUPLICATES" ]]; then
    echo "ERROR: Duplicate module filenames:"
    echo "$DUPLICATES"
    echo "Cannot safely create a flat modules ZIP."
    exit 1
fi

# ============================================================
# TEMPORARY PACKAGING DIRECTORY
# Original AnyKernel3 folder is never modified.
# ============================================================

PACKAGE_TMP="$(mktemp -d "$KERNEL_DIR/.kernel-package.XXXXXX")"

cleanup_package() {
    if [[ -n "${PACKAGE_TMP:-}" && -d "$PACKAGE_TMP" ]]; then
        rm -rf -- "$PACKAGE_TMP"
    fi
}

trap cleanup_package EXIT

AK3_STAGE="$PACKAGE_TMP/AnyKernel3"
MODULE_STAGE="$PACKAGE_TMP/modules/system/lib/modules"

mkdir -p "$AK3_STAGE"
mkdir -p "$MODULE_STAGE"

# Copy your manually maintained flash ZIP template.
cp -a "$FLASH_DIR/." "$AK3_STAGE/"

# Remove Git metadata only from the temporary copy.
rm -rf -- "$AK3_STAGE/.git"

# ============================================================
# KERNEL ZIP
# ============================================================

echo
echo "============================================================"
echo "Packaging kernel ZIP..."
echo "============================================================"

cp -f "$IMAGE" "$AK3_STAGE/Image"
cp -f "$IMAGE_GZ" "$AK3_STAGE/Image.gz-dtb"
cp -f "$DTBO" "$AK3_STAGE/dtbo.img"

cd "$AK3_STAGE"

zip -r1 "$KERNEL_ZIP" . \
    -x "README.md" \
    -x "*placeholder*" \
    -x ".git/*"

cd "$KERNEL_DIR"

# ============================================================
# MODULES ZIP
# Original flat layout: system/lib/modules/*.ko
# ============================================================

echo
echo "============================================================"
echo "Packaging modules ZIP..."
echo "============================================================"

while IFS= read -r -d '' module; do
    cp -f "$module" "$MODULE_STAGE/"
done < <(find "$MOD_STAGING" -type f -name '*.ko' -print0)

PACKAGED_MODULE_COUNT="$(
    find "$MODULE_STAGE" -maxdepth 1 -type f -name '*.ko' | wc -l
)"

if [[ "$PACKAGED_MODULE_COUNT" -ne "$MODULE_COUNT" ]]; then
    echo "ERROR: Module count mismatch."
    exit 1
fi

cd "$PACKAGE_TMP/modules"

zip -r1 "$MODULE_ZIP" system

cd "$KERNEL_DIR"

# ============================================================
# VERIFY ZIP FILES
# ============================================================

echo
echo "============================================================"
echo "Verifying ZIP archives..."
echo "============================================================"

zip -T "$KERNEL_ZIP"
zip -T "$MODULE_ZIP"

if [[ ! -s "$KERNEL_ZIP" || ! -s "$MODULE_ZIP" ]]; then
    echo "ERROR: ZIP file missing or empty."
    exit 1
fi

# ============================================================
# BUILD SUMMARY
# ============================================================

echo
echo "============================================================"
echo "BUILD COMPLETED SUCCESSFULLY"
echo "============================================================"

echo
echo "Device: $DEVICE"

echo
echo "Kernel ZIP:"
ls -lh "$KERNEL_ZIP"

echo
echo "Modules ZIP:"
ls -lh "$MODULE_ZIP"

echo
echo "Modules packaged: $PACKAGED_MODULE_COUNT"
echo "Build time: ${SECONDS}s"

echo
echo "Original flash ZIP folder preserved:"
echo "$FLASH_DIR"

echo
echo "Both ZIP files are ready."
