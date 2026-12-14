#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
# 上游撤掉了带版本号的下载地址（形如 Reeden/<版本>/Reeden-<版本>-linux-x86_64.deb），
# 现在只提供一个不带版本号的 latest 文件
ASSET_URL="${ASSET_URL:-https://download.reeden.app/Reeden/latest/Reeden-linux-x86_64.deb}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command awk
require_command curl
require_command makepkg
require_command bsdtar
require_command sha256sum

current_pkgver=""
current_pkgrel=""
current_sha256=""
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_sha256="$(awk -F"'" '/^[[:space:]]*sha256sums=/ {print $2; exit}' "${PKGBUILD_PATH}")"
fi

if ! curl -fsSIL -A 'Mozilla/5.0' "${ASSET_URL}" >/dev/null; then
  printf 'latest deb URL not available: %s\n' "${ASSET_URL}" >&2
  exit 1
fi

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

asset_file="Reeden-linux-x86_64.deb"
curl -fL --retry 5 --retry-all-errors "${ASSET_URL}" -o "${tmpdir}/${asset_file}" >/dev/null
asset_sha256="$(sha256sum "${tmpdir}/${asset_file}" | awk '{print $1}')"

# 下载地址不带版本号，版本号读 deb 包里 control 文件的 Version 字段
control_archive="$(bsdtar -tf "${tmpdir}/${asset_file}" | sed -nE 's|^(control\.tar\.[a-z0-9]+)$|\1|p' | head -n1)"
if [[ -z "${control_archive}" ]]; then
  printf 'control archive not found in %s\n' "${ASSET_URL}" >&2
  exit 1
fi
pkgver="$(bsdtar -xOf "${tmpdir}/${asset_file}" "${control_archive}" |
  bsdtar -xOf - ./control |
  sed -nE 's/^Version:[[:space:]]*//p' |
  head -n1 |
  tr -d '\r')"
if [[ ! "${pkgver}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\+[0-9]+)?$ ]]; then
  printf 'failed to parse Reeden version from deb control: %s\n' "${pkgver}" >&2
  exit 1
fi

if [[ -n "${current_pkgver}" && "${current_pkgver}" != "${pkgver}" ]] &&
  [[ "$(vercmp "${pkgver}" "${current_pkgver}")" == -1 ]]; then
  printf 'upstream deb version %s is older than the packaged %s\n' "${pkgver}" "${current_pkgver}" >&2
  exit 1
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

pkgname=reeden
_pkgname=reeden
_appname=Reeden
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Modern cross-platform ebook reader (prebuilt binary)'
arch=('x86_64')
url='https://reeden.app/cn/download'
license=('NOASSERTION')
depends=('gtk3' 'libayatana-appindicator' 'sqlite' 'xdg-user-dirs')
provides=("reeden-bin=\${pkgver}")
options=('!strip')
source=("\${_appname}-\${pkgver}-linux-x86_64.deb::https://download.reeden.app/\${_appname}/latest/Reeden-linux-x86_64.deb")
sha256sums=('${asset_sha256}')

package() {
  local _extractdir

  _extractdir="\$(mktemp -d)"
  trap 'rm -rf "\${_extractdir}"' EXIT

  bsdtar -C "\${_extractdir}" -xf "\${srcdir}/\${_appname}-\${pkgver}-linux-x86_64.deb"
  bsdtar -C "\${pkgdir}" -xf "\${_extractdir}/data.tar.zst"

  install -dm755 "\${pkgdir}/usr/bin"
  ln -s '/usr/share/reeden/reeden' "\${pkgdir}/usr/bin/reeden"

  sed -i \\
    -e 's/^Categories=.*/Categories=Office;Viewer;/' \\
    "\${pkgdir}/usr/share/applications/reeden.desktop"
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf 'updated reeden to %s-%s\n' "${pkgver}" "${pkgrel}"
