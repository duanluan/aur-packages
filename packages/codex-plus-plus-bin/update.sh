#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
REPO='BigPizzaV3/CodexPlusPlus'
LATEST_API_URL="${LATEST_API_URL:-https://api.github.com/repos/${REPO}/releases/latest}"
RELEASES_API_URL="${RELEASES_API_URL:-https://api.github.com/repos/${REPO}/releases?per_page=15}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command awk
require_command curl
require_command jq
require_command makepkg
require_command mktemp
require_command sha256sum

curl_headers=(
  -H 'Accept: application/vnd.github+json'
  -H 'X-GitHub-Api-Version: 2022-11-28'
)

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

tmpdir="$(mktemp -d -p /var/tmp codex-plus-plus-bin.XXXXXX)"
trap 'rm -rf "${tmpdir}"' EXIT

pick_release_filter='
  [.[]
    | select(.draft == false and .prerelease == false)
    | select(.tag_name | test("^v[0-9]"))
    | (.tag_name | ltrimstr("v")) as $ver
    | select(
        ([.assets[].name] | index("CodexPlusPlus-" + $ver + "-linux-x86_64.pkg.tar.zst")) != null
        and
        ([.assets[].name] | index("CodexPlusPlus-" + $ver + "-linux-arm64.deb")) != null
      )
  ][0] // empty
'

# 先查 releases/latest（体积小，且 curl 写到文件避免重试时拼出半截 JSON）；
# 如果最新正式版的 Linux 可选产物还没传完，再回退查最近 15 个版本
selected_release=''
if curl -fsSL --retry 5 --retry-all-errors "${curl_headers[@]}" \
  "${LATEST_API_URL}" -o "${tmpdir}/latest.json"; then
  selected_release="$(jq -c "[.] | ${pick_release_filter}" "${tmpdir}/latest.json")"
fi

if [[ -z "${selected_release}" ]]; then
  curl -fsSL --retry 5 --retry-all-errors "${curl_headers[@]}" \
    "${RELEASES_API_URL}" -o "${tmpdir}/releases.json"
  selected_release="$(jq -c "${pick_release_filter}" "${tmpdir}/releases.json")"
fi

if [[ -z "${selected_release}" ]]; then
  printf 'failed to resolve a stable release with Linux x86_64 and arm64 assets\n' >&2
  exit 1
fi

tag_name="$(printf '%s\n' "${selected_release}" | jq -r '.tag_name')"
pkgver="${tag_name#v}"

x86_64_asset="CodexPlusPlus-${pkgver}-linux-x86_64.pkg.tar.zst"
aarch64_asset="CodexPlusPlus-${pkgver}-linux-arm64.deb"

asset_field() {
  local asset_name="$1"
  local field="$2"

  printf '%s\n' "${selected_release}" | jq -r \
    --arg name "${asset_name}" --arg field "${field}" \
    '.assets[] | select(.name == $name) | .[$field] // empty' | head -n1
}

sha256sums_url="$(asset_field 'SHA256SUMS.txt' 'browser_download_url')"
sha256sums_text=''
if [[ -n "${sha256sums_url}" ]] && curl -fsSL --retry 5 --retry-all-errors "${sha256sums_url}" -o "${tmpdir}/SHA256SUMS.txt" 2>/dev/null; then
  sha256sums_text="$(<"${tmpdir}/SHA256SUMS.txt")"
fi

resolve_asset_sha256() {
  local asset_name="$1"
  local sha256=''
  local asset_digest
  local asset_url

  if [[ -n "${sha256sums_text}" ]]; then
    sha256="$(printf '%s\n' "${sha256sums_text}" | awk -v name="${asset_name}" '$2 == name {print tolower($1); exit}')"
  fi

  if [[ ! "${sha256}" =~ ^[[:xdigit:]]{64}$ ]]; then
    asset_digest="$(asset_field "${asset_name}" 'digest')"
    sha256="${asset_digest#sha256:}"
  fi

  if [[ ! "${sha256}" =~ ^[[:xdigit:]]{64}$ ]]; then
    asset_url="$(asset_field "${asset_name}" 'browser_download_url')"
    if [[ -z "${asset_url}" ]]; then
      printf 'failed to resolve download URL for %s\n' "${asset_name}" >&2
      exit 1
    fi
    curl -fL --retry 5 --retry-all-errors "${asset_url}" -o "${tmpdir}/${asset_name}" >/dev/null 2>&1
    sha256="$(sha256sum "${tmpdir}/${asset_name}" | awk '{print $1}')"
  fi

  printf '%s\n' "${sha256}"
}

x86_64_sha256="$(resolve_asset_sha256 "${x86_64_asset}")"
aarch64_sha256="$(resolve_asset_sha256 "${aarch64_asset}")"

current_pkgver=''
current_pkgrel=''
current_x86_64_sha256=''
current_aarch64_sha256=''
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_x86_64_sha256="$(awk -F"'" '/^sha256sums_x86_64=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_aarch64_sha256="$(awk -F"'" '/^sha256sums_aarch64=/ {print $2; exit}' "${PKGBUILD_PATH}")"
fi

if [[ "${current_pkgver}" == "${pkgver}" &&
      "${current_pkgrel}" =~ ^[0-9]+$ &&
      "${current_x86_64_sha256}" == "${x86_64_sha256}" &&
      "${current_aarch64_sha256}" == "${aarch64_sha256}" ]]; then
  pkgrel="${current_pkgrel}"
elif [[ "${current_pkgver}" == "${pkgver}" && "${current_pkgrel}" =~ ^[0-9]+$ ]]; then
  pkgrel="$((current_pkgrel + 1))"
else
  pkgrel=1
fi

cat > "${PKGBUILD_PATH}" <<EOF
# Maintainer: duanluan <duanluan@outlook.com>

pkgname=codex-plus-plus-bin
_pkgname=codex-plus-plus
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Codex++ unified desktop manager and local gateway for AI coding agents (prebuilt binary)'
arch=('x86_64' 'aarch64')
url='https://github.com/BigPizzaV3/CodexPlusPlus'
license=('AGPL-3.0-only')
depends=(
  'alsa-lib'
  'dbus'
  'gcc-libs'
  'glib2'
  'gtk3'
  'hicolor-icon-theme'
  'libayatana-appindicator'
  'libsoup3'
  'openssl'
  'sqlite'
  'webkit2gtk-4.1'
)
provides=("codex-plus-plus=\${pkgver}")
# 只与旧版 1.2.x 桥接包冲突；1:2.9.12 起 codex-plus-plus 是指向本包的过渡包，不能冲突
conflicts=('codex-plus-plus<1:2.9.12')
options=('!strip' '!debug')
source_x86_64=("CodexPlusPlus-\${pkgver}-linux-x86_64.pkg.tar.zst::https://github.com/BigPizzaV3/CodexPlusPlus/releases/download/v\${pkgver}/CodexPlusPlus-\${pkgver}-linux-x86_64.pkg.tar.zst")
source_aarch64=("CodexPlusPlus-\${pkgver}-linux-arm64.deb::https://github.com/BigPizzaV3/CodexPlusPlus/releases/download/v\${pkgver}/CodexPlusPlus-\${pkgver}-linux-arm64.deb")
noextract=(
  "CodexPlusPlus-\${pkgver}-linux-x86_64.pkg.tar.zst"
  "CodexPlusPlus-\${pkgver}-linux-arm64.deb"
)
sha256sums_x86_64=('${x86_64_sha256}')
sha256sums_aarch64=('${aarch64_sha256}')

package() {
  case "\${CARCH}" in
    x86_64)
      # 上游已直接在 Arch 容器里打出原生 pacman 包，只提取 usr/，跳过包内自带的 .PKGINFO/.MTREE 等元数据
      bsdtar -C "\${pkgdir}" \\
        -xf "\${srcdir}/CodexPlusPlus-\${pkgver}-linux-x86_64.pkg.tar.zst" \\
        usr
      if [[ -f "\${pkgdir}/usr/share/licenses/\${_pkgname}/LICENSE" ]]; then
        install -Dm644 "\${pkgdir}/usr/share/licenses/\${_pkgname}/LICENSE" \\
          "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE"
        rm -rf "\${pkgdir}/usr/share/licenses/\${_pkgname}"
      fi
      ;;
    aarch64)
      local extract_dir="\${srcdir}/deb-extract"
      local data_archives

      rm -rf "\${extract_dir}"
      install -dm755 "\${extract_dir}"
      bsdtar -C "\${extract_dir}" -xf "\${srcdir}/CodexPlusPlus-\${pkgver}-linux-arm64.deb"

      data_archives=("\${extract_dir}"/data.tar.*)
      if (( \${#data_archives[@]} != 1 )) || [[ ! -f "\${data_archives[0]}" ]]; then
        printf 'unable to locate the Debian data archive\n' >&2
        return 1
      fi
      bsdtar -C "\${pkgdir}" -xf "\${data_archives[0]}"

      if [[ -f "\${pkgdir}/usr/share/doc/\${_pkgname}/LICENSE" ]]; then
        install -Dm644 "\${pkgdir}/usr/share/doc/\${_pkgname}/LICENSE" \\
          "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE"
        rm -f "\${pkgdir}/usr/share/doc/\${_pkgname}/LICENSE"
      fi
      ;;
    *)
      printf 'unsupported architecture: %s\n' "\${CARCH}" >&2
      return 1
      ;;
  esac
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s\n' "${pkgver}"
