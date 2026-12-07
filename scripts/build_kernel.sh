#!/usr/bin/env bash
set -euo pipefail

ENABLE_SUKISU="${ENABLE_SUKISU:-true}"
ENABLE_SUSFS="${ENABLE_SUSFS:-true}"
ENABLE_DROIDSPACES="${ENABLE_DROIDSPACES:-true}"
LTO_MODE="${LTO_MODE:-thin}"
WORKSPACE="${GITHUB_WORKSPACE:-$(pwd)}"

export CLANG_BIN="$WORKSPACE/toolchains/aosp-clang/clang-r450784d/bin"
export BUILD_TOOLS_BIN="$WORKSPACE/toolchains/build-tools/linux-x86/bin"
export PATH="$CLANG_BIN:$BUILD_TOOLS_BIN:$PATH"
export KERNEL_ROOT="$WORKSPACE/kernel_ws"

git config --global user.name "BuildBot"
git config --global user.email "buildbot@users.noreply.github.com"

if [ ! -x "$CLANG_BIN/clang" ]; then
  mkdir -p "$WORKSPACE/toolchains"
  rm -rf "$WORKSPACE/toolchains/aosp-clang" "$WORKSPACE/toolchains/build-tools" "$WORKSPACE/toolchains/mkbootimg"
  git clone --depth=1 --filter=blob:none --sparse \
    https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86 \
    -b android13-release "$WORKSPACE/toolchains/aosp-clang"
  git -C "$WORKSPACE/toolchains/aosp-clang" sparse-checkout set --cone clang-r450784d
  git clone --depth=1 \
    https://android.googlesource.com/kernel/prebuilts/build-tools \
    -b main-kernel-build-2024 "$WORKSPACE/toolchains/build-tools"
  git clone --depth=1 \
    https://android.googlesource.com/platform/system/tools/mkbootimg \
    -b main-kernel-build-2024 "$WORKSPACE/toolchains/mkbootimg"
fi

rm -rf "$KERNEL_ROOT" "$WORKSPACE/gki_helper" "$WORKSPACE/Droidspaces-OSS" \
  "$WORKSPACE/AnyKernel3" "$WORKSPACE/susfs4ksu" "$WORKSPACE/dist" "$WORKSPACE/rejects"
mkdir -p "$KERNEL_ROOT" "$WORKSPACE/dist"

git clone --depth=20 \
  https://github.com/LineageOS/android_kernel_xiaomi_sm8550.git \
  -b lineage-24.0 "$KERNEL_ROOT/common"

if git -C "$KERNEL_ROOT/common" cat-file -e 4c4b5e60e7e9ff^{commit} 2>/dev/null; then
  git -C "$KERNEL_ROOT/common" checkout 4c4b5e60e7e9ff
fi
TARGET_HASH=$(git -C "$KERNEL_ROOT/common" rev-parse --short=12 HEAD)
echo "Kernel base commit: $TARGET_HASH"

git clone --depth=1 https://github.com/Jeep-dev/GKI_KernelSU_SUSFS.git -b dev "$WORKSPACE/gki_helper"
git clone --depth=1 https://github.com/ravindu644/Droidspaces-OSS.git "$WORKSPACE/Droidspaces-OSS"
git clone --depth=1 https://github.com/WildKernels/AnyKernel3.git -b gki-2.0 "$WORKSPACE/AnyKernel3"
rm -rf "$WORKSPACE/AnyKernel3/.git"

if [ "$ENABLE_SUKISU" = "true" ]; then
  KSU_BRANCH="main"
  if [ "$ENABLE_SUSFS" = "true" ]; then
    KSU_BRANCH="builtin"
  fi
  git clone https://github.com/SukiSU-Nova/SukiSU-Nova.git -b "$KSU_BRANCH" "$KERNEL_ROOT/KernelSU"
  cd "$KERNEL_ROOT/common/drivers"
  ln -sf ../../KernelSU/kernel kernelsu
  grep -q "kernelsu" Makefile || printf "\nobj-\$(CONFIG_KSU) += kernelsu/\n" >> Makefile
  grep -q 'drivers/kernelsu/Kconfig' Kconfig || sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' Kconfig
fi

if [ "$ENABLE_SUKISU" = "true" ] && [ "$ENABLE_SUSFS" = "true" ]; then
  git clone --depth=1 https://gitlab.com/simonpunk/susfs4ksu.git -b gki-android13-5.15 "$WORKSPACE/susfs4ksu"
  cd "$KERNEL_ROOT"
  ANDROID_VERSION=android13 \
  KERNEL_VERSION=5.15 \
  KSU_VARIANT=SukiSU \
  OS_PATCH_LEVEL=2026-11 \
  SUB_LEVEL=223 \
  SUSFS4KSU="$WORKSPACE/susfs4ksu" \
  KERNEL_PATCHES="" \
  LEGACY_SUKISU_CONFIG="" \
  bash "$WORKSPACE/gki_helper/scripts/susfs_fixes/apply.sh"

  cd "$KERNEL_ROOT/common"
  REJS=$(find . -type f -name '*.rej' | sed "s|^\\./||" | while IFS= read -r r; do
    if git ls-files --error-unmatch -- "$r" >/dev/null 2>&1 && git diff --quiet -- "$r" 2>/dev/null; then
      echo "Skipping upstream tracked .rej: $r" >&2
      continue
    fi
    echo "$r"
  done | sort || true)
  if [ -n "$REJS" ]; then
    echo "::error::SUSFS patch produced .rej files:"
    echo "$REJS"
    mkdir -p "$WORKSPACE/rejects"
    for r in $REJS; do
      mkdir -p "$WORKSPACE/rejects/$(dirname "$r")"
      cp "$r" "$WORKSPACE/rejects/$r"
      [ -f "${r%.rej}" ] && cp "${r%.rej}" "$WORKSPACE/rejects/${r%.rej}"
    done
    exit 1
  fi
fi

if [ "$ENABLE_DROIDSPACES" = "true" ]; then
  cd "$KERNEL_ROOT/common"
  patch -p1 < "$WORKSPACE/Droidspaces-OSS/Documentation/resources/kernel-patches/GKI/below-kernel-6.12/001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch"
  REJS=$(find . -type f -name '*.rej' | sed "s|^\\./||" | while IFS= read -r r; do
    if git ls-files --error-unmatch -- "$r" >/dev/null 2>&1 && git diff --quiet -- "$r" 2>/dev/null; then
      echo "Skipping upstream tracked .rej: $r" >&2
      continue
    fi
    echo "$r"
  done | sort || true)
  if [ -n "$REJS" ]; then
    echo "::error::DroidSpaces patch produced .rej files:"
    echo "$REJS"
    exit 1
  fi
fi

cd "$KERNEL_ROOT/common"
sed -i "s/^echo \"\$res\"$/echo \"-g${TARGET_HASH}\"/" scripts/setlocalversion

cat > "$KERNEL_ROOT/custom.fragment" << 'FRAG'
# CONFIG_LOCALVERSION_AUTO is not set
CONFIG_LOCALVERSION=""
FRAG

if [ "$LTO_MODE" = "thin" ]; then
  cat >> "$KERNEL_ROOT/custom.fragment" << 'FRAG'
CONFIG_LTO_CLANG_THIN=y
# CONFIG_LTO_CLANG_FULL is not set
FRAG
fi

if [ "$ENABLE_DROIDSPACES" = "true" ]; then
  cat >> "$KERNEL_ROOT/custom.fragment" << 'FRAG'
CONFIG_SYSVIPC=y
CONFIG_POSIX_MQUEUE=y
CONFIG_IPC_NS=y
CONFIG_PID_NS=y
CONFIG_USER_NS=y
CONFIG_DEVTMPFS=y
CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y
CONFIG_IP6_NF_NAT=y
CONFIG_IP6_NF_TARGET_MASQUERADE=y
CONFIG_MACVLAN=y
CONFIG_IP_NF_TARGET_REJECT=y
CONFIG_IP6_NF_TARGET_REJECT=y
CONFIG_NETFILTER_XT_TARGET_LOG=y
CONFIG_NETFILTER_XT_MATCH_RECENT=y
CONFIG_IP_SET=y
CONFIG_IP_SET_HASH_IP=y
CONFIG_IP_SET_HASH_NET=y
CONFIG_NETFILTER_XT_SET=y
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_TMPFS_XATTR=y
FRAG
fi

if [ "$ENABLE_SUKISU" = "true" ]; then
  cat >> "$KERNEL_ROOT/custom.fragment" << 'FRAG'
CONFIG_KSU=y
FRAG
  if [ "$ENABLE_SUSFS" = "true" ]; then
    cat >> "$KERNEL_ROOT/custom.fragment" << 'FRAG'
CONFIG_KSU_SUSFS=y
CONFIG_KSU_SUSFS_SUS_PATH=y
CONFIG_KSU_SUSFS_SUS_MOUNT=y
CONFIG_KSU_SUSFS_SUS_KSTAT=y
CONFIG_KSU_SUSFS_SPOOF_UNAME=y
CONFIG_KSU_SUSFS_ENABLE_LOG=y
CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y
CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
CONFIG_KSU_SUSFS_SUS_MAP=y
FRAG
  fi
fi

mkdir -p "$KERNEL_ROOT/out"
ARCH=arm64 LLVM=1 LLVM_IAS=1 ./scripts/kconfig/merge_config.sh \
  -m -O "$KERNEL_ROOT/out" \
  arch/arm64/configs/gki_defconfig \
  arch/arm64/configs/vendor/kalama_GKI.config \
  arch/arm64/configs/vendor/vermeer_GKI.config \
  "$KERNEL_ROOT/custom.fragment"

make O="$KERNEL_ROOT/out" ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
make O="$KERNEL_ROOT/out" ARCH=arm64 LLVM=1 LLVM_IAS=1 prepare

UTS=$(grep -o '"[^"]*"' "$KERNEL_ROOT/out/include/generated/utsrelease.h" | tr -d '"')
echo "UTS_RELEASE=$UTS"
if [ "$UTS" != "5.15.223-g${TARGET_HASH}" ]; then
  echo "::error::Unexpected UTS_RELEASE: $UTS (expected 5.15.223-g${TARGET_HASH})"
  exit 1
fi

export KBUILD_BUILD_TIMESTAMP="Sat Dec 05 06:42:58 UTC 2026"
export KBUILD_BUILD_USER="root"
export KBUILD_BUILD_HOST="build"
export KBUILD_BUILD_VERSION="1"

ccache -z || true
make -j"$(nproc)" O="$KERNEL_ROOT/out" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__" headers_install
make -j"$(nproc)" O="$KERNEL_ROOT/out" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CC="ccache clang" HOSTCC="clang" HOSTCXX="clang++" \
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__" Image modules
ccache -s || true

strings "$KERNEL_ROOT/out/arch/arm64/boot/Image" | grep 'Linux version' | head -n 3

IMAGE="$KERNEL_ROOT/out/arch/arm64/boot/Image"
cp "$IMAGE" "$WORKSPACE/dist/Image"
cp "$KERNEL_ROOT/out/.config" "$WORKSPACE/dist/kernel.config"
cp "$KERNEL_ROOT/out/Module.symvers" "$WORKSPACE/dist/Module.symvers"

cp "$IMAGE" "$WORKSPACE/AnyKernel3/Image"
(cd "$WORKSPACE/AnyKernel3" && zip -r9 "$WORKSPACE/dist/LineageOS24-vermeer-5.15.223-AnyKernel3.zip" .)

openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORKSPACE/boot_sign.pem"
python3 "$WORKSPACE/toolchains/mkbootimg/mkbootimg.py" \
  --header_version 4 \
  --kernel "$IMAGE" \
  --os_version 17.0.0 \
  --os_patch_level 2026-11 \
  --output "$WORKSPACE/dist/boot.img"
"$BUILD_TOOLS_BIN/avbtool" add_hash_footer \
  --partition_name boot \
  --partition_size 201326592 \
  --image "$WORKSPACE/dist/boot.img" \
  --algorithm SHA256_RSA2048 \
  --key "$WORKSPACE/boot_sign.pem"

(cd "$WORKSPACE/dist" && sha256sum * > SHA256SUMS.txt)
ls -lh "$WORKSPACE/dist/"
