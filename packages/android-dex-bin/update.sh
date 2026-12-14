#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
REPO="Shrey113/Android-Dex"
# 上游从 v.1.0 起不再提供 android_dex_linux.tar.gz，改为 zip 包着一个 AppImage 和一个启动脚本
ASSET_NAME="Android_Dex_Linux_x64.zip"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

curl_retry() {
  curl \
    --fail \
    --location \
    --show-error \
    --silent \
    --retry 6 \
    --retry-delay 5 \
    --retry-connrefused \
    --retry-all-errors \
    --connect-timeout 20 \
    "$@"
}

latest_release_tag() {
  local headers

  headers="$(curl -fsSLI "https://github.com/${REPO}/releases/latest")"
  printf '%s\n' "${headers}" |
    sed -nE 's|^[Ll]ocation: .*/releases/tag/([^[:space:]\r]+).*|\1|p' |
    tail -n1
}

require_command awk
require_command curl
require_command makepkg
require_command sed
require_command sha256sum

tag_name="${TAG_NAME:-$(latest_release_tag)}"
if [[ -z "${tag_name}" ]]; then
  printf 'failed resolve latest Android-Dex release tag\n' >&2
  exit 1
fi

pkgver="${tag_name#Android-Dex-v.}"
if [[ "${pkgver}" == "${tag_name}" ]]; then
  pkgver="${tag_name#Android-Dex-v}"
fi
if [[ "${pkgver}" == "${tag_name}" ]]; then
  pkgver="${tag_name#v}"
fi
if [[ -z "${pkgver}" || "${pkgver}" == "${tag_name}" ]]; then
  printf 'failed parse pkgver from tag: %s\n' "${tag_name}" >&2
  exit 1
fi

asset_url="https://github.com/${REPO}/releases/download/${tag_name}/${ASSET_NAME}"
source_file="android-dex-${pkgver}.zip"

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

if [[ -f "${SCRIPT_DIR}/${source_file}" ]]; then
  asset_path="${SCRIPT_DIR}/${source_file}"
else
  asset_path="${tmpdir}/${source_file}"
  curl_retry --output "${asset_path}" "${asset_url}"
fi

asset_sha256="$(sha256sum "${asset_path}" | awk '{print $1}')"

current_pkgver=""
current_pkgrel=""
current_sha256=""
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_sha256="$(awk -F"'" '/^[[:space:]]*sha256sums=/ {print $2; exit}' "${PKGBUILD_PATH}")"
fi

if [[ "${current_pkgver}" == "${pkgver}" && "${current_pkgrel}" =~ ^[0-9]+$ ]]; then
  if [[ "${current_sha256}" == "${asset_sha256}" ]]; then
    pkgrel="${current_pkgrel}"
  else
    pkgrel="$((current_pkgrel + 1))"
  fi
else
  pkgrel=1
fi

cat > "${PKGBUILD_PATH}" <<EOF
# Maintainer: duanluan <duanluan@outlook.com>
pkgname=android-dex-bin
_pkgname=android-dex
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Transform Android devices into a desktop experience (prebuilt Linux bundle)'
arch=('x86_64')
url='https://github.com/Shrey113/Android-Dex'
license=('NOASSERTION')
depends=(
  'bash'
  'gtk3'
  'alsa-lib'
  'libglvnd'
  'mesa'
)
optdepends=(
  'android-udev: Android USB device permissions'
  'librsvg: SVG images through the bundled gdk-pixbuf loader'
  'xdg-utils: open links from the app in the default browser'
)
provides=('android-dex')
conflicts=('android-dex')
options=('!strip' '!lto')
source=("\${_pkgname}-\${pkgver}.zip::https://github.com/${REPO}/releases/download/${tag_name}/${ASSET_NAME}")
noextract=("\${_pkgname}-\${pkgver}.zip")
sha256sums=('${asset_sha256}')

package() {
  local install_root="\${pkgdir}/opt/\${_pkgname}"
  local appimage="Android_Dex_Linux_x64.AppImage"

  # 解开 zip 后运行 AppImage 自带的解包功能（不需要 FUSE），得到 squashfs-root 目录
  cd "\${srcdir}"
  bsdtar -xf "\${_pkgname}-\${pkgver}.zip"
  chmod +x "\${srcdir}/\${appimage}"
  "\${srcdir}/\${appimage}" --appimage-extract >/dev/null

  install -dm755 "\${install_root}"
  cp -a squashfs-root/. "\${install_root}/"

  # AppImage 自带的解包功能会把目录都建成 700、可执行文件给成 777，装到 /opt 下后普通用户进不去。
  # 这里改回 755 / 644；哪些文件可执行以解包结果里有没有执行位为准
  find "\${install_root}" -type d -exec chmod 755 {} +
  find "\${install_root}" -type f -perm /111 -exec chmod 755 {} +
  find "\${install_root}" -type f ! -perm /111 -exec chmod 644 {} +

  install -Dm644 "squashfs-root/usr/share/applications/Android_Dex.desktop" \\
    "\${pkgdir}/usr/share/applications/\${_pkgname}.desktop"
  install -Dm644 "squashfs-root/usr/share/icons/hicolor/256x256/apps/Android_Dex.png" \\
    "\${pkgdir}/usr/share/icons/hicolor/256x256/apps/\${_pkgname}.png"
  sed -i \\
    -e 's|^Exec=.*|Exec=android-dex|' \\
    -e 's|^Icon=.*|Icon=android-dex|' \\
    "\${pkgdir}/usr/share/applications/\${_pkgname}.desktop"

  # 上游的 run_android_dex.sh 在启动前会关掉 JACK 探测，避免音频初始化卡住几秒；AppRun 里没有这一项
  install -Dm755 /dev/stdin "\${pkgdir}/usr/bin/\${_pkgname}" <<'SCRIPT'
#!/bin/sh
CPAL_DISABLE_JACK="\${CPAL_DISABLE_JACK:-1}"
export CPAL_DISABLE_JACK
exec /opt/android-dex/AppRun "\$@"
SCRIPT
}
EOF

(cd "${SCRIPT_DIR}" && makepkg --printsrcinfo > "${SRCINFO_PATH}")
printf '%s\n' "${pkgver}"
