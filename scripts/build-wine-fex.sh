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
  -DOVERRIDE_VERSION="$FEX_TAG"
cmake --build "$WORK/fex-build" --parallel 4
DESTDIR="$PKG" cmake --install "$WORK/fex-build"

# LLVM-MinGW を使って Wine ARM64EC をビルド
export PATH="$WORK/src/llvm-mingw-${LLVM_TAG}-ucrt-ubuntu-22.04-aarch64/bin:$PATH"
cd "$WORK/src/${WINE_TAG}"
./configure --prefix=/opt/wine-arm64ec
make -j4
make DESTDIR="$PKG" install

# デバッグ情報を削減
find "$PKG/opt/fex-emu" "$PKG/opt/wine-arm64ec/lib" -type f \
  -name '*.so' -print0 | xargs -0 -r -n 20 llvm-strip --strip-unneeded
for binary in wine wineserver widl winebuild winegcc wmc wrc winedump; do
  if [[ -f "$PKG/opt/wine-arm64ec/bin/$binary" ]]; then
    llvm-strip --strip-unneeded "$PKG/opt/wine-arm64ec/bin/$binary"
  fi
done

install -d "$PKG/opt/wine-arm64ec/share/wine-arm64ec-builds"
{
  echo "wine=$WINE_TAG"
  echo "fex=$FEX_TAG"
  echo "llvm_mingw=$LLVM_TAG"
  echo "architecture=aarch64"
} > "$PKG/opt/wine-arm64ec/share/wine-arm64ec-builds/BUILD_INFO"

# 梱包前のバージョンとアーキテクチャを確認
file "$PKG/opt/wine-arm64ec/bin/wine" | grep -F 'ARM aarch64'
LD_LIBRARY_PATH="$PKG/opt/wine-arm64ec/lib/wine/aarch64-unix:$PKG/opt/wine-arm64ec/lib" \
  "$PKG/opt/wine-arm64ec/bin/wine" --version | grep -F "wine-${WINE_VERSION}"
"$PKG/opt/fex-emu/bin/FEXGetConfig" --version | grep -F "$FEX_VERSION"

cd "$WORK"
tar -C "$PKG" -cJf "$WORK/$ARCHIVE" opt
sha256sum "$WORK/$ARCHIVE" > "$WORK/$ARCHIVE.sha256"
mkdir -p "${GITHUB_WORKSPACE:-/tmp}"
cp "$WORK/$ARCHIVE" "$WORK/$ARCHIVE.sha256" "${GITHUB_WORKSPACE:-/tmp}/"
du -sh "$WORK/$ARCHIVE"
