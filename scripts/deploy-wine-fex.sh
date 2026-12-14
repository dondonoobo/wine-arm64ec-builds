#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C

WINE_VERSION="${1:-11.23}"
FEX_VERSION="${2:-2612.1}"
ARCHIVE="/tmp/wine-${WINE_VERSION}-fex-${FEX_VERSION}-arm64ec.tar.xz"
CHECKSUM="${ARCHIVE}.sha256"
STAGE="/var/tmp/wine-${WINE_VERSION}-fex-${FEX_VERSION}.staging"
WINE_FINAL="/opt/wine-arm64ec-${WINE_VERSION}"
FEX_FINAL="/opt/fex-emu-${FEX_VERSION}"
WINE_BACKUP="/opt/.wine-arm64ec-${WINE_VERSION}.previous"
FEX_BACKUP="/opt/.fex-emu-${FEX_VERSION}.previous"

if [[ $EUID -ne 0 ]]; then
  echo "Run this script with sudo." >&2
  exit 1
fi
cd /tmp
sha256sum -c "$(basename "$CHECKSUM")"

if pgrep -x wineserver >/dev/null || pgrep -x wine >/dev/null || \
   pgrep -x FEX >/dev/null || pgrep -x FEXInterpreter >/dev/null; then
  echo "Wine or FEX processes are running. Stop them before deployment." >&2
  exit 1
fi

rm -rf -- "$STAGE"
install -d -m 755 "$STAGE"
tar -xJf "$ARCHIVE" -C "$STAGE"
chown -R root:root "$STAGE"
test -x "$STAGE/opt/wine-arm64ec/bin/wine"
test -x "$STAGE/opt/fex-emu/bin/FEX"
test -x "$STAGE/opt/fex-emu/bin/FEXGetConfig"
# ARM64X/ARM64EC DLL は aarch64-windows に入る
for arch in i386-windows x86_64-windows aarch64-windows; do
  test -s "$STAGE/opt/wine-arm64ec/lib/wine/$arch/kernel32.dll"
done
for module in libwow64fex.dll libarm64ecfex.dll; do
  test -s "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-windows/$module"
done
for module in libwow64fex.so libarm64ecfex.so; do
  test -s "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-unix/$module"
done
cmp -s "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-windows/libwow64fex.dll" \
  "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit.dll"
cmp -s "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-windows/libarm64ecfex.dll" \
  "$STAGE/opt/wine-arm64ec/lib/wine/aarch64-windows/xtajit64.dll"

# Neoverse N1 非対応の SVE を含むパッケージは適用しない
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
done < <(find "$STAGE/opt/fex-emu/bin" "$STAGE/opt/fex-emu/lib" -type f -print0)
echo 'FEX_SVE_CHECK=PASS'

PREVIOUS_WINE="$(readlink -f /opt/wine-arm64ec-current 2>/dev/null || true)"
PREVIOUS_FEX="$(readlink -f /opt/fex-emu-current 2>/dev/null || true)"
if [[ -z "$PREVIOUS_WINE" && -d /opt/wine-arm64ec ]]; then
  PREVIOUS_WINE=/opt/wine-arm64ec
fi
if [[ -z "$PREVIOUS_FEX" && -d /opt/fex-emu ]]; then
  PREVIOUS_FEX=/opt/fex-emu
fi

rm -rf -- "$WINE_BACKUP" "$FEX_BACKUP"
if [[ -d "$WINE_FINAL" ]]; then
  mv "$WINE_FINAL" "$WINE_BACKUP"
fi
if [[ -d "$FEX_FINAL" ]]; then
  mv "$FEX_FINAL" "$FEX_BACKUP"
fi
mv "$STAGE/opt/wine-arm64ec" "$WINE_FINAL"
mv "$STAGE/opt/fex-emu" "$FEX_FINAL"
rm -rf -- "$STAGE"

ln -sfn "$WINE_FINAL" /opt/wine-arm64ec-current
ln -sfn "$FEX_FINAL" /opt/fex-emu-current
for name in wine wineboot winecfg wineserver; do
  ln -sfn "/opt/wine-arm64ec-current/bin/$name" "/usr/local/bin/$name"
done
for name in FEX FEXBash FEXInterpreter FEXRootFSFetcher FEXGetConfig; do
  if [[ -e "/opt/fex-emu-current/bin/$name" ]]; then
    ln -sfn "/opt/fex-emu-current/bin/$name" "/usr/local/bin/$name"
  fi
done

cleanup_smoke() {
  HOME=/tmp/wine-fex-smoke-home WINEPREFIX=/tmp/wine-fex-smoke-prefix \
    /opt/wine-arm64ec-current/bin/wineserver -k >/dev/null 2>&1 || true
  rm -rf /tmp/wine-fex-smoke-home /tmp/wine-fex-smoke-prefix
}

restore_previous() {
  trap - ERR
  echo "Deployment failed. Restoring the previous Wine/FEX installation." >&2
  cleanup_smoke
  rm -rf -- "$WINE_FINAL" "$FEX_FINAL"
  if [[ -d "$WINE_BACKUP" ]]; then
    mv "$WINE_BACKUP" "$WINE_FINAL"
  fi
  if [[ -d "$FEX_BACKUP" ]]; then
    mv "$FEX_BACKUP" "$FEX_FINAL"
  fi
  if [[ -n "$PREVIOUS_WINE" && -d "$PREVIOUS_WINE" ]]; then
    ln -sfn "$PREVIOUS_WINE" /opt/wine-arm64ec-current
  fi
  if [[ -n "$PREVIOUS_FEX" && -d "$PREVIOUS_FEX" ]]; then
    ln -sfn "$PREVIOUS_FEX" /opt/fex-emu-current
  fi
}
trap restore_previous ERR

# 新しいバイナリと Wine Prefix の初期化を検証
LD_LIBRARY_PATH="/opt/wine-arm64ec-current/lib/wine/aarch64-unix:/opt/wine-arm64ec-current/lib" \
  /opt/wine-arm64ec-current/bin/wine --version | grep -F "wine-${WINE_VERSION}"
/opt/fex-emu-current/bin/FEXGetConfig --version | grep -F "$FEX_VERSION"
rm -rf /tmp/wine-fex-smoke-home /tmp/wine-fex-smoke-prefix
install -d -m 755 /tmp/wine-fex-smoke-home /tmp/wine-fex-smoke-prefix
HOME=/tmp/wine-fex-smoke-home WINEPREFIX=/tmp/wine-fex-smoke-prefix WINEDEBUG=-all DISPLAY= \
  LD_LIBRARY_PATH="/opt/wine-arm64ec-current/lib/wine/aarch64-unix:/opt/wine-arm64ec-current/lib" \
  timeout 900 /opt/wine-arm64ec-current/bin/wine cmd /c ver | grep -F 'Microsoft Windows'
# MT4 などの 32bit x86 アプリに必要な WOW64/FEX パスも実際に起動して確認
HOME=/tmp/wine-fex-smoke-home WINEPREFIX=/tmp/wine-fex-smoke-prefix WINEDEBUG=-all DISPLAY= \
  LD_LIBRARY_PATH="/opt/wine-arm64ec-current/lib/wine/aarch64-unix:/opt/wine-arm64ec-current/lib" \
  timeout 300 /opt/wine-arm64ec-current/bin/wine 'C:\windows\syswow64\cmd.exe' /c ver \
  | grep -F 'Microsoft Windows'
HOME=/tmp/wine-fex-smoke-home WINEPREFIX=/tmp/wine-fex-smoke-prefix WINEDEBUG=-all DISPLAY= \
  LD_LIBRARY_PATH="/opt/wine-arm64ec-current/lib/wine/aarch64-unix:/opt/wine-arm64ec-current/lib" \
  timeout 300 /opt/wine-arm64ec-current/bin/wine \
  /opt/wine-arm64ec-current/lib/wine/x86_64-windows/cmd.exe /c ver | grep -F 'Microsoft Windows'
cleanup_smoke

trap - ERR
rm -f -- "$ARCHIVE" "$CHECKSUM"
echo "WINE_FEX_DEPLOY=PASS wine=$WINE_VERSION fex=$FEX_VERSION"
