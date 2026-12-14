#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive
# FEX のスクリプトは python3 を直接呼ぶため、システム Python を優先する
export PATH="/usr/bin:${PATH}"

WINE_TAG="${1:-wine-11.23}"
FEX_TAG="${2:-FEX-2612.1}"
LLVM_TAG="${3:-20261202}"
WINE_VERSION="${WINE_TAG#wine-}"
FEX_VERSION="${FEX_TAG#FEX-}"
WORK="${RUNNER_TEMP:-/tmp}/wine-fex-build"
PKG="$WORK/pkg"
ARCHIVE="wine-${WINE_VERSION}-fex-${FEX_VERSION}-arm64ec.tar.xz"

sudo -n apt-get update
sudo -n apt-get install -y --no-install-recommends \
  build-essential flex bison clang llvm lld ccache curl ca-certificates xz-utils git \
  cmake ninja-build pkg-config python3-setuptools python3-packaging binfmt-support squashfs-tools squashfuse \
  libssl-dev libx11-dev libxext-dev libxfixes-dev libxrandr-dev libxi-dev libxinerama-dev \
  libxcursor-dev libxcomposite-dev libxdamage-dev libxrender-dev libxkbcommon-dev libxkbfile-dev \
  libxcb1-dev libxcb-util-dev libxcb-keysyms1-dev libxcb-image0-dev libxcb-shm0-dev \
  libxcb-xfixes0-dev libxcb-dri3-dev libxcb-present-dev libxcb-randr0-dev libxcb-glx0-dev \
  libxcb-dri2-0-dev libxcb-render0-dev libxcb-shape0-dev libxcb-sync-dev libxcb-xkb-dev \
  libfreetype-dev libfontconfig-dev libpng-dev libjpeg-dev libtiff-dev libwebp-dev liblcms2-dev \
  libxml2-dev libxslt1-dev libgl1-mesa-dev libglu1-mesa-dev libosmesa6-dev libegl1-mesa-dev \
  libvulkan-dev libpulse-dev libasound2-dev libudev-dev libgnutls28-dev libsqlite3-dev \
  zlib1g-dev libbz2-dev liblzma-dev libzstd-dev libopenal-dev libmpg123-dev libvorbis-dev \
  libflac-dev libspeex-dev libspeexdsp-dev libopus-dev libmp3lame-dev libtwolame-dev \
  libshine-dev libjxl-dev libaom-dev libdav1d-dev libvpx-dev libtheora-dev libvdpau-dev \
  libdrm-dev libgbm-dev libepoxy-dev libunwind-dev libdw-dev libelf-dev libdwarf-dev \
  libffi-dev libncurses-dev libpopt-dev libcap-dev libselinux1-dev libsystemd-dev libdbus-1-dev

rm -rf "$WORK"
mkdir -p "$WORK/src" "$PKG"
cd "$WORK/src"

# 公式ソースを取得（FEX は submodule も必要）
git clone --recurse-submodules --depth 1 --shallow-submodules \
  --branch "$FEX_TAG" https://github.com/FEX-Emu/FEX.git "FEX-${FEX_TAG}"
curl -fL --retry 3 \
  "https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_TAG}/llvm-mingw-${LLVM_TAG}-ucrt-ubuntu-22.04-aarch64.tar.xz" \
  -o llvm-mingw.tar.xz
curl -fL --retry 3 "https://dl.winehq.org/wine/source/11.x/${WINE_TAG}.tar.xz" \
  -o "${WINE_TAG}.tar.xz"
curl -fL --retry 3 "https://dl.winehq.org/wine/source/11.x/sha512sums.asc" \
  -o sha512sums.asc
if grep " ${WINE_TAG}.tar.xz$" sha512sums.asc | sha512sum -c -; then
  echo "Wine source SHA-512 verification passed"
else
  echo "Unable to verify the Wine source" >&2
  exit 1
fi

tar -xJf llvm-mingw.tar.xz
tar -xJf "${WINE_TAG}.tar.xz"

# FEX を ARM64 ネイティブでビルド
CC=clang CXX=clang++ cmake -S "FEX-${FEX_TAG}" -B "$WORK/fex-build" -G Ninja \
  -DCMAKE_INSTALL_PREFIX=/opt/fex-emu \
  -DCMAKE_BUILD_TYPE=Release \
  -DUSE_LINKER=lld \
  -DENABLE_LTO=True \
  -DBUILD_TESTING=False \
  -DENABLE_ASSERTIONS=False \
  -DBUILD_FEXCONFIG=OFF \
  -DPython_EXECUTABLE=/usr/bin/python3 \
  -DTUNE_CPU=neoverse-n1 \
  -DTUNE_ARCH=generic \
  -DOVERRIDE_VERSION="$FEX_TAG"
cmake --build "$WORK/fex-build" --parallel 4
DESTDIR="$PKG" cmake --install "$WORK/fex-build"

# LLVM-MinGW を使って Wine ARM64EC をビルド
export PATH="$WORK/src/llvm-mingw-${LLVM_TAG}-ucrt-ubuntu-22.04-aarch64/bin:$PATH"
cd "$WORK/src/${WINE_TAG}"
./configure --prefix=/opt/wine-arm64ec --enable-archs=i386,x86_64,aarch64,arm64ec
grep -q '^PE_ARCHS =  i386 x86_64 aarch64 arm64ec$' config.status
make -j4
make DESTDIR="$PKG" install

# FEX 公式の wine_build 手順で Wine 用 Windows/Unix モジュールをビルド
FEX_SRC="$WORK/src/FEX-${FEX_TAG}"
FEX_WINE_PKG="$WORK/fex-wine-pkg"
mkdir -p "$FEX_WINE_PKG"
for target in wow64 arm64ec; do
  if [[ "$target" == wow64 ]]; then
    triple=aarch64-w64-mingw32
  else
    triple=arm64ec-w64-mingw32
  fi
  cmake -S "$FEX_SRC" -B "$WORK/fex-wine-$target" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE="$FEX_SRC/Data/CMake/toolchain_mingw.cmake" \
    -DMINGW_TRIPLE="$triple" \
    -DCMAKE_INSTALL_PREFIX=/opt/wine-arm64ec \
    -DCMAKE_INSTALL_LIBDIR=/opt/wine-arm64ec/lib/wine/aarch64-windows \
    -DENABLE_LTO=False \
    -DENABLE_ASSERTIONS=False \
    -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
    -DBUILD_TESTING=False \
    -DTUNE_ARCH=generic \
    -DTUNE_CPU=none \
    -DRANGES_NATIVE=OFF
  cmake --build "$WORK/fex-wine-$target" --parallel 4
  DESTDIR="$FEX_WINE_PKG" cmake --install "$WORK/fex-wine-$target"
done
CC=/usr/bin/clang CXX=/usr/bin/clang++ \
  cmake -S "$FEX_SRC/Source/Windows/UnixLib" -B "$WORK/fex-wine-unixlib" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/opt/wine-arm64ec \
    -DCMAKE_INSTALL_LIBDIR=/opt/wine-arm64ec/lib/wine/aarch64-unix
cmake --build "$WORK/fex-wine-unixlib" --parallel 4
DESTDIR="$FEX_WINE_PKG" cmake --install "$WORK/fex-wine-unixlib"

# 公式 wine_dll_artifacts と同じ実行モジュールだけを Wine に追加
for module in libwow64fex.dll libarm64ecfex.dll; do
  install -m 755 "$FEX_WINE_PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/$module" \
    "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/$module"
done
for module in libwow64fex.so libarm64ecfex.so; do
  install -m 755 "$FEX_WINE_PKG/opt/wine-arm64ec/lib/wine/aarch64-unix/$module" \
    "$PKG/opt/wine-arm64ec/lib/wine/aarch64-unix/$module"
done
# Wine は WOW64 に xtajit.dll、ARM64EC に xtajit64.dll を読み込む
install -m 755 "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/libwow64fex.dll" \
  "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit.dll"
install -m 755 "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/libarm64ecfex.dll" \
  "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit64.dll"

# 32bit x86 と x86-64 の DLL も確認（ARM64X/ARM64EC は aarch64-windows に入る）
for arch in i386-windows x86_64-windows aarch64-windows; do
  test -s "$PKG/opt/wine-arm64ec/lib/wine/$arch/kernel32.dll"
done
for module in libwow64fex.dll libarm64ecfex.dll; do
  test -s "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/$module"
done
for module in libwow64fex.so libarm64ecfex.so; do
  test -s "$PKG/opt/wine-arm64ec/lib/wine/aarch64-unix/$module"
done
cmp -s "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/libwow64fex.dll" \
  "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit.dll"
cmp -s "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/libarm64ecfex.dll" \
  "$PKG/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit64.dll"

# デバッグ情報を削減
find "$PKG/opt/fex-emu" "$PKG/opt/wine-arm64ec/lib" -type f \
  -name '*.so' -print0 | xargs -0 -r -n 20 llvm-strip --strip-unneeded
for binary in wine wineserver widl winebuild winegcc wmc wrc winedump; do
  if [[ -f "$PKG/opt/wine-arm64ec/bin/$binary" ]]; then
    llvm-strip --strip-unneeded "$PKG/opt/wine-arm64ec/bin/$binary"
  fi
done

# Ampere A1 / Neoverse N1 にはない SVE がランナー由来で混入していないか検査
while IFS= read -r -d '' binary; do
  if ! file -b "$binary" | grep -q 'ELF 64-bit.*ARM aarch64'; then
    continue
  fi
  sve_count="$(objdump -d "$binary" | awk '
    /^[[:space:]]*[0-9a-f]+:/ && /[[:space:]]z[0-9]+\.[bhsd]([[:space:],]|$)/ { count++ }
    END { print count + 0 }
  ')"
  if (( sve_count > 0 )); then
    echo "SVE instructions found in Neoverse N1 package: $binary ($sve_count)" >&2
    exit 1
  fi
done < <(find "$PKG/opt/fex-emu/bin" "$PKG/opt/fex-emu/lib" -type f -print0)
echo 'FEX_SVE_CHECK=PASS'

install -d "$PKG/opt/wine-arm64ec/share/wine-arm64ec-builds"
{
  echo "wine=$WINE_TAG"
  echo "fex=$FEX_TAG"
  echo "llvm_mingw=$LLVM_TAG"
  echo "architecture=aarch64"
  echo "wine_archs=i386,x86_64,aarch64,arm64ec"
  echo "fex_tune_cpu=neoverse-n1"
  echo "fex_tune_arch=generic"
} > "$PKG/opt/wine-arm64ec/share/wine-arm64ec-builds/BUILD_INFO"

# 梱包前のバージョンとアーキテクチャを確認
file "$PKG/opt/wine-arm64ec/bin/wine" | grep -F 'ARM aarch64'
LD_LIBRARY_PATH="$PKG/opt/wine-arm64ec/lib/wine/aarch64-unix:$PKG/opt/wine-arm64ec/lib" \
  "$PKG/opt/wine-arm64ec/bin/wine" --version | grep -F "wine-${WINE_VERSION}"
"$PKG/opt/fex-emu/bin/FEXGetConfig" --version | grep -F "$FEX_VERSION"

# ARM64・32bit x86・x86-64 を一時 Prefix で起動確認（ユーザーの Prefix は使わない）
install -d "$WORK/smoke-home" "$WORK/smoke-prefix"
export LD_LIBRARY_PATH="$PKG/opt/wine-arm64ec/lib/wine/aarch64-unix:$PKG/opt/wine-arm64ec/lib"
HOME="$WORK/smoke-home" WINEPREFIX="$WORK/smoke-prefix" WINEDEBUG=-all DISPLAY= \
  timeout 900 "$PKG/opt/wine-arm64ec/bin/wine" cmd /c ver | grep -F 'Microsoft Windows'
HOME="$WORK/smoke-home" WINEPREFIX="$WORK/smoke-prefix" WINEDEBUG=-all DISPLAY= \
  timeout 300 "$PKG/opt/wine-arm64ec/bin/wine" 'C:\windows\syswow64\cmd.exe' /c ver \
  | grep -F 'Microsoft Windows'
HOME="$WORK/smoke-home" WINEPREFIX="$WORK/smoke-prefix" WINEDEBUG=-all DISPLAY= \
  timeout 300 "$PKG/opt/wine-arm64ec/bin/wine" \
  "$PKG/opt/wine-arm64ec/lib/wine/x86_64-windows/cmd.exe" /c ver | grep -F 'Microsoft Windows'
HOME="$WORK/smoke-home" WINEPREFIX="$WORK/smoke-prefix" \
  "$PKG/opt/wine-arm64ec/bin/wineserver" -k || true
rm -rf "$WORK/smoke-home" "$WORK/smoke-prefix"
unset LD_LIBRARY_PATH

cd "$WORK"
tar -C "$PKG" -cJf "$WORK/$ARCHIVE" opt
sha256sum "$ARCHIVE" > "$ARCHIVE.sha256"
mkdir -p "${GITHUB_WORKSPACE:-/tmp}"
cp "$WORK/$ARCHIVE" "$WORK/$ARCHIVE.sha256" "${GITHUB_WORKSPACE:-/tmp}/"
du -sh "$WORK/$ARCHIVE"
