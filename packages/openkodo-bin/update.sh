#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
# 官方 GitHub releases：tag 形如 v0.1.3-openkodo，Linux 资产名固定 openkodo-linux.tar.gz
RELEASE_API='https://api.github.com/repos/OpenKodo/openkodo/releases/latest'
RAW_BASE='https://raw.githubusercontent.com/OpenKodo/openkodo'

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command awk
require_command curl
require_command jq
require_command magick
require_command makepkg
require_command sha256sum

curl_flags=(-fsSL --retry 5 --retry-all-errors --max-time 600)
curl_headers=(-H 'Accept: application/vnd.github+json')

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

release_json="$(curl "${curl_flags[@]}" "${curl_headers[@]}" "${RELEASE_API}")"
release_tag="$(printf '%s\n' "${release_json}" | jq -r '.tag_name // empty')"
pkgver="${release_tag#v}"
pkgver="${pkgver%-openkodo}"

if [[ -z "${release_tag}" || ! "${release_tag}" =~ ^v[0-9] ]] \
  || [[ ! "${pkgver}" =~ ^[0-9A-Za-z][0-9A-Za-z._+-]*$ ]]; then
  printf 'failed to resolve latest openkodo release tag\n' >&2
  exit 1
fi

archive_url="$(printf '%s\n' "${release_json}" \
  | jq -r --arg name 'openkodo-linux.tar.gz' \
    '.assets[] | select(.name == $name) | .browser_download_url' | head -n1)"
if [[ -z "${archive_url}" || "${archive_url}" == 'null' ]]; then
  printf 'release %s has no openkodo-linux.tar.gz asset\n' "${release_tag}" >&2
  exit 1
fi

curl "${curl_flags[@]}" "${archive_url}" -o "${tmpdir}/openkodo-linux.tar.gz"
archive_sha256="$(sha256sum "${tmpdir}/openkodo-linux.tar.gz" | awk '{print $1}')"

curl "${curl_flags[@]}" "${RAW_BASE}/${release_tag}/LICENSE" -o "${tmpdir}/LICENSE"
license_sha256="$(sha256sum "${tmpdir}/LICENSE" | awk '{print $1}')"

# 图标：官方 electron-builder 从 resources/build/icon.icns 生成 hicolor 图标，
# 仓库里同一源图也有一份 PNG；缩到 512（hicolor 没有 1024x1024 目录）。
# 默认设置下 ImageMagick 会把生成时间写进 png，同一张图每次运行校验和都不一样，
# 版本没变也会被当成有变化而把 pkgrel 加 1，所以把记录时间的块去掉
curl "${curl_flags[@]}" "${RAW_BASE}/${release_tag}/resources/build/icon.png" \
  -o "${tmpdir}/icon.png"
magick "${tmpdir}/icon.png" -resize 512x512 \
  -define png:exclude-chunk=date,time "${SCRIPT_DIR}/openkodo.png"
icon_sha256="$(sha256sum "${SCRIPT_DIR}/openkodo.png" | awk '{print $1}')"

desktop_sha256="$(sha256sum "${SCRIPT_DIR}/openkodo.desktop" | awk '{print $1}')"

# PKGBUILD 里只有 4 个 64 位十六进制串，就是 sha256sums 的四项（按序）：
# 压缩包、LICENSE、desktop、图标
current_pkgver=''
current_pkgrel=''
current_archive_sha256=''
current_license_sha256=''
current_icon_sha256=''
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  mapfile -t current_sums < <(grep -oE '[0-9a-f]{64}' "${PKGBUILD_PATH}" | head -n4)
  current_archive_sha256="${current_sums[0]:-}"
  current_license_sha256="${current_sums[1]:-}"
  current_icon_sha256="${current_sums[3]:-}"
fi

if [[ "${current_pkgver}" == "${pkgver}" \
  && "${current_archive_sha256}" == "${archive_sha256}" \
  && "${current_license_sha256}" == "${license_sha256}" \
  && "${current_icon_sha256}" == "${icon_sha256}" \
  && "${current_pkgrel}" =~ ^[0-9]+$ ]]; then
  pkgrel="${current_pkgrel}"
elif [[ "${current_pkgver}" == "${pkgver}" && "${current_pkgrel}" =~ ^[0-9]+$ ]]; then
  pkgrel="$((current_pkgrel + 1))"
else
  pkgrel=1
fi

cat > "${PKGBUILD_PATH}" <<EOF
# Maintainer: duanluan <duanluan@outlook.com>
#
# OpenKodo Code 是 MIT 开源项目（Orca 的 fork），官方 Linux 产物只有预编译的
# tar.gz（源码要走完整的 pnpm + electron-builder 构建链），按
# docs/aur-packaging-rules.md 第 1 节，预编译产物加 -bin 后缀。
#
# 官方 deb/rpm 装到 /opt/OpenKodo：GUI 主程序在应用根目录，CLI 入口是
# resources/bin/openkodo（app 内的 CLI 安装器往用户 PATH 装的也是这个名字）。
# 本包跟随官方布局：/usr/bin/openkodo 打开 IDE，CLI shim 挂在
# /usr/bin/openkodo-ide（官方 deb 的 after-install 对系统级 CLI 用的名字）。
#
# 官方目前只有 x64 的 Linux 构建，暂无 aarch64（electron-builder 配置里已预留
# arm64 产物名，等上游发布后可加）。

pkgname=openkodo-bin
_pkgname=openkodo
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Agent IDE for the OpenKodo subscription (official prebuilt build)'
arch=('x86_64')
url='https://openkodo.dev/'
license=('MIT')
# 打包的 Electron 运行时自带全套依赖库，这里列的是主程序实际加载的系统库
depends=(
  'alsa-lib'
  'at-spi2-core'
  'cairo'
  'dbus'
  'gcc-libs'
  'gdk-pixbuf2'
  'glib2'
  'glibc'
  'gtk3'
  'hicolor-icon-theme'
  'libcloudproviders'
  'libcups'
  'libdrm'
  'libepoxy'
  'libnotify'
  'libsecret'
  'libx11'
  'libxcb'
  'libxcomposite'
  'libxdamage'
  'libxext'
  'libxfixes'
  'libxkbcommon'
  'libxrandr'
  'libxss'
  'libxtst'
  'mesa'
  'nspr'
  'nss'
  'pango'
  'systemd-libs'
  'util-linux-libs'
  'wayland'
  'xdg-utils'
)
# 官方 deb 声明的可选运行组件：computer-use 智能体和无头 serve 模式
optdepends=(
  'libappindicator-gtk3: system tray icon support'
  'python: agent computer-use runtime'
  'python-gobject: agent computer-use desktop automation'
  'xdotool: agent computer-use input automation'
  'xclip: agent computer-use clipboard access'
  'xorg-server-xvfb: headless openkodo serve mode'
)
provides=("\${_pkgname}")
conflicts=("\${_pkgname}")
options=('!strip' '!debug')
_base_url="https://github.com/OpenKodo/openkodo/releases/download/v\${pkgver}-openkodo"
source=(
  "openkodo-linux-\${pkgver}.tar.gz::\${_base_url}/openkodo-linux.tar.gz"
  "LICENSE-\${pkgver}::https://raw.githubusercontent.com/OpenKodo/openkodo/v\${pkgver}-openkodo/LICENSE"
  'openkodo.desktop'
  'openkodo.png'
)
noextract=("openkodo-linux-\${pkgver}.tar.gz")
sha256sums=('${archive_sha256}'
            '${license_sha256}'
            '${desktop_sha256}'
            '${icon_sha256}')

package() {
  local upstream_root="\${pkgdir}/opt/OpenKodo"

  # 官方发布的关键文件齐了才继续，防止上游改布局后打出空包
  for required_path in \\
    "\${srcdir}/openkodo-linux-\${pkgver}.tar.gz"; do
    [[ -s "\${required_path}" ]] || {
      printf 'missing required upstream path: %s\n' "\${required_path}" >&2
      return 1
    }
  done

  # 官方 deb 的安装目录就是 /opt/OpenKodo（after-install.sh 的第一个探测路径）
  install -dm755 "\${upstream_root}"
  bsdtar -C "\${upstream_root}" --strip-components=1 -xf \\
    "\${srcdir}/openkodo-linux-\${pkgver}.tar.gz"

  for required_path in \\
    "\${upstream_root}/openkodo" \\
    "\${upstream_root}/chrome-sandbox" \\
    "\${upstream_root}/resources/app.asar" \\
    "\${upstream_root}/resources/bin/openkodo" \\
    "\${upstream_root}/LICENSE.electron.txt" \\
    "\${upstream_root}/LICENSES.chromium.html"; do
    [[ -e "\${required_path}" ]] || {
      printf 'missing required upstream path: %s\n' "\${required_path}" >&2
      return 1
    }
  done

  # Electron 沙箱助手保持 setuid：无特权 user namespaces 的主机上也要能跑
  chmod 4755 "\${upstream_root}/chrome-sandbox"

  # GUI 主程序；CLI shim 用官方 deb 的系统级命令名 openkodo-ide
  install -dm755 "\${pkgdir}/usr/bin"
  ln -s '/opt/OpenKodo/openkodo' "\${pkgdir}/usr/bin/\${_pkgname}"
  ln -s '/opt/OpenKodo/resources/bin/openkodo' "\${pkgdir}/usr/bin/openkodo-ide"

  # 图标 512x512：hicolor 的 index.theme 没有 1024x1024 目录，放那里找不到
  install -Dm644 "\${srcdir}/openkodo.png" \\
    "\${pkgdir}/usr/share/icons/hicolor/512x512/apps/\${_pkgname}.png"

  # desktop 入口：StartupWMClass/Categories/MimeType 都取自官方
  # electron-builder.config.cjs 的 linux 段
  install -Dm644 "\${srcdir}/openkodo.desktop" \\
    "\${pkgdir}/usr/share/applications/\${_pkgname}.desktop"

  # 许可证：上游 MIT 文本 + 包内自带的 Electron/Chromium 声明
  install -Dm644 "\${srcdir}/LICENSE-\${pkgver}" \\
    "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE"
  install -Dm644 "\${upstream_root}/LICENSE.electron.txt" \\
    "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE.electron.txt"
  install -Dm644 "\${upstream_root}/LICENSES.chromium.html" \\
    "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSES.chromium.html"
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s\n' "${pkgver}"
