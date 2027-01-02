#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
RELEASE_API_URL="${RELEASE_API_URL:-https://api.github.com/repos/duanluan/wuyou-docs-releases/releases/latest}"
RELEASE_LATEST_URL="${RELEASE_LATEST_URL:-https://github.com/duanluan/wuyou-docs-releases/releases/latest}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command curl
require_command jq
require_command makepkg
require_command sha256sum

curl_headers=(
  -H 'Accept: application/vnd.github+json'
  -H 'X-GitHub-Api-Version: 2022-11-28'
)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

latest_release_tag() {
  local headers

  headers="$(curl -fsSLI --retry 3 --retry-delay 2 --retry-connrefused --connect-timeout 20 "${RELEASE_LATEST_URL}")"
  printf '%s\n' "${headers}" | sed -nE 's|^[Ll]ocation: .*/releases/tag/([^[:space:]\r]+).*|\1|p' | tail -n1
}

# 探测 GitHub API 一次；没带 token 被限流返回 403 时不反复重试，改读 releases/latest 跳转地址取标签
release_json=""
if release_json="$(curl --fail --location --silent --connect-timeout 20 \
  "${curl_headers[@]}" "${RELEASE_API_URL}" 2>/dev/null)"; then
  tag_name="$(printf '%s\n' "${release_json}" | jq -r '.tag_name')"
  pkgver="${tag_name#v}"
  asset_name="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_amd64.deb"))][0].name')"
  asset_url="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_amd64.deb"))][0].browser_download_url')"
  asset_digest="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_amd64.deb"))][0].digest')"
  arm_asset_name="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_arm64.deb"))][0].name')"
  arm_asset_url="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_arm64.deb"))][0].browser_download_url')"
  arm_asset_digest="$(printf '%s\n' "${release_json}" | jq -r --arg version "${pkgver}" '[.assets[] | select(.name == ("wuyou-docs_" + $version + "_arm64.deb"))][0].digest')"
else
  release_json=""
  tag_name="$(latest_release_tag)"
  pkgver="${tag_name#v}"
  asset_name="wuyou-docs_${pkgver}_amd64.deb"
  asset_url="https://github.com/duanluan/wuyou-docs-releases/releases/download/${tag_name}/${asset_name}"
  asset_digest=""
  arm_asset_name="wuyou-docs_${pkgver}_arm64.deb"
  arm_asset_url="https://github.com/duanluan/wuyou-docs-releases/releases/download/${tag_name}/${arm_asset_name}"
  arm_asset_digest=""
fi
pkgrel="${PKGREL:-1}"

if [[ -z "${tag_name}" || "${tag_name}" == "null" || -z "${pkgver}" ]]; then
  printf 'failed to resolve latest tag\n' >&2
  exit 1
fi

if [[ -z "${asset_name}" || "${asset_name}" == "null" || -z "${asset_url}" || "${asset_url}" == "null" ]]; then
  printf 'failed to resolve amd64 deb asset\n' >&2
  exit 1
fi

if [[ -z "${arm_asset_name}" || "${arm_asset_name}" == "null" || -z "${arm_asset_url}" || "${arm_asset_url}" == "null" ]]; then
  printf 'failed to resolve arm64 deb asset\n' >&2
  exit 1
fi

pkgbuild_asset_url="${asset_url/\/download\/${tag_name}\//\/download\/v\$\{pkgver\}\/}"
pkgbuild_asset_url="${pkgbuild_asset_url/${asset_name}/\$\{_pkgname\}_\$\{pkgver\}_amd64.deb}"
pkgbuild_arm_asset_url="${arm_asset_url/\/download\/${tag_name}\//\/download\/v\$\{pkgver\}\/}"
pkgbuild_arm_asset_url="${pkgbuild_arm_asset_url/${arm_asset_name}/\$\{_pkgname\}_\$\{pkgver\}_arm64.deb}"
if [[ -n "${asset_digest}" && "${asset_digest}" != "null" ]]; then
  asset_sha256="${asset_digest#sha256:}"
else
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "${tmpdir}"' EXIT
  curl -fL --retry 5 --retry-delay 2 --retry-connrefused --connect-timeout 20 "${asset_url}" -o "${tmpdir}/${asset_name}" >/dev/null 2>&1
  asset_sha256="$(sha256sum "${tmpdir}/${asset_name}" | awk '{print $1}')"
fi
if [[ -n "${arm_asset_digest}" && "${arm_asset_digest}" != "null" ]]; then
  arm_asset_sha256="${arm_asset_digest#sha256:}"
else
  tmpdir="${tmpdir:-$(mktemp -d)}"
  trap 'rm -rf "${tmpdir}"' EXIT
  curl -fL --retry 5 --retry-delay 2 --retry-connrefused --connect-timeout 20 "${arm_asset_url}" -o "${tmpdir}/${arm_asset_name}" >/dev/null 2>&1
  arm_asset_sha256="$(sha256sum "${tmpdir}/${arm_asset_name}" | awk '{print $1}')"
fi

cat > "${PKGBUILD_PATH}" <<EOF
# Maintainer: duanluan <duanluan@outlook.com>

pkgname=wuyou-docs
_pkgname=wuyou-docs
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Local-first desktop document workspace (prebuilt binary)'
arch=('x86_64' 'aarch64')
url='https://github.com/duanluan/wuyou-docs-releases'
license=('NOASSERTION')
depends=('gtk3' 'webkit2gtk-4.1')
provides=("wuyou-docs-bin=\${pkgver}")
options=('!strip')
source_x86_64=("\${_pkgname}_\${pkgver}_amd64.deb::${pkgbuild_asset_url}")
source_aarch64=("\${_pkgname}_\${pkgver}_arm64.deb::${pkgbuild_arm_asset_url}")
sha256sums_x86_64=('${asset_sha256}')
sha256sums_aarch64=('${arm_asset_sha256}')

package() {
  local _app_dir _app_source _deb_arch _desktop_dir _desktop_file _desktop_source _extractdir
  _extractdir="\$(mktemp -d)"
  trap 'rm -rf "\${_extractdir}"' EXIT

  case "\${CARCH}" in
    x86_64) _deb_arch='amd64' ;;
    aarch64) _deb_arch='arm64' ;;
  esac

  bsdtar -C "\${_extractdir}" -xf "\${srcdir}/\${_pkgname}_\${pkgver}_\${_deb_arch}.deb"
  bsdtar -C "\${pkgdir}" -xf "\${_extractdir}/data.tar.gz"

  _app_dir="\${pkgdir}/usr/lib/wuyou-docs"
  if [[ ! -d "\${_app_dir}" ]]; then
    _app_source="\$(find "\${pkgdir}/usr/lib" -mindepth 1 -maxdepth 1 -type d -print -quit)"
    if [[ -z "\${_app_source}" ]]; then
      printf 'wuyou-docs app directory not found\n' >&2
      return 1
    fi
    mv "\${_app_source}" "\${_app_dir}"
  fi

  _desktop_dir="\${pkgdir}/usr/share/applications"
  _desktop_file="\${_desktop_dir}/wuyou-docs.desktop"
  if [[ ! -f "\${_desktop_file}" ]]; then
    _desktop_source="\$(find "\${_desktop_dir}" -maxdepth 1 -type f -name '*.desktop' -print -quit)"
    if [[ -z "\${_desktop_source}" ]]; then
      printf 'wuyou-docs desktop entry not found\n' >&2
      return 1
    fi
    mv "\${_desktop_source}" "\${_desktop_file}"
  fi

  sed -i \
    -e 's/^Name=.*/Name=Wuyou Docs/' \
    -e '/^Name\[en\]=/d' \
    -e '/^Name\[en_US\]=/d' \
    -e '/^Name\[zh\]=/d' \
    -e '/^Name\[zh_CN\]=/d' \
    -e '/^Name\[zh_HK\]=/d' \
    -e '/^Name\[zh_MO\]=/d' \
    -e '/^Name\[zh_TW\]=/d' \
    -e 's/^Comment=.*/Comment=Local-first desktop document workspace/' \
    -e 's/^Categories=.*/Categories=Office;WordProcessor;/' \
    "\${_desktop_file}"
  sed -i '/^Name=/a Name[en]=Wuyou Docs\nName[en_US]=Wuyou Docs\nName[zh]=无尤文档\nName[zh_CN]=无尤文档\nName[zh_HK]=無尤文檔\nName[zh_MO]=無尤文檔\nName[zh_TW]=無尤文檔' "\${_desktop_file}"
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s\n' "${pkgver}"
