#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
# 官方安装脚本用的发布清单：版本号和各平台二进制的官方 sha256 都在里面
MANIFEST_URL='https://raw.atomgit.com/atomgit_atomcode/atomcode/raw/main/latest.json'
DOWNLOAD_BASE='https://atomgit.com/atomgit_atomcode/atomcode/releases/download'
LICENSE_URL='https://raw.atomgit.com/atomgit_atomcode/atomcode/raw/main/LICENSE'

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command awk
require_command bsdtar
require_command curl
require_command jq
require_command makepkg
require_command sha256sum

curl_flags=(-fsSL --retry 5 --retry-all-errors --max-time 300)

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

manifest="$(curl "${curl_flags[@]}" "${MANIFEST_URL}")"
release_tag="$(printf '%s\n' "${manifest}" | jq -r '.version // empty')"
pkgver="${release_tag#v}"

if [[ -z "${release_tag}" || ! "${release_tag}" =~ ^v[0-9] ]] \
  || [[ ! "${pkgver}" =~ ^[0-9A-Za-z][0-9A-Za-z._+-]*$ ]]; then
  printf 'failed to resolve latest atomcode release from latest.json\n' >&2
  exit 1
fi

# latest.json 里的 sha256 是裸二进制的校验值（安装脚本直接下载裸二进制）。
# 本包装的是同版本的 .tar.gz（体积小得多，里面就是同一个文件），所以下载后解出
# 里面的原子二进制，拿它的校验值和清单对上，再给 .tar.gz 自己算一个。
sha256_x64=''
sha256_arm64=''
for arch in x64 arm64; do
  asset="atomcode-${release_tag}-linux-${arch}.tar.gz"
  curl "${curl_flags[@]}" "${DOWNLOAD_BASE}/${release_tag}/${asset}" -o "${tmpdir}/${asset}"

  inner_sha256="$(bsdtar -xOf "${tmpdir}/${asset}" atomcode | sha256sum | awk '{print $1}')"
  expected_sha256="$(printf '%s\n' "${manifest}" | jq -r --arg key "linux-${arch}" '.binaries[$key].sha256')"
  if [[ "${inner_sha256}" != "${expected_sha256}" ]]; then
    printf '%s: binary inside the tarball has sha256 %s, latest.json says %s\n' \
      "${asset}" "${inner_sha256}" "${expected_sha256}" >&2
    exit 1
  fi

  if [[ "${arch}" == 'x64' ]]; then
    sha256_x64="$(sha256sum "${tmpdir}/${asset}" | awk '{print $1}')"
  else
    sha256_arm64="$(sha256sum "${tmpdir}/${asset}" | awk '{print $1}')"
  fi
done

if [[ -z "${sha256_x64}" || -z "${sha256_arm64}" ]]; then
  printf 'failed to compute tarball checksums\n' >&2
  exit 1
fi

curl "${curl_flags[@]}" "${LICENSE_URL}" -o "${tmpdir}/LICENSE"
license_sha256="$(sha256sum "${tmpdir}/LICENSE" | awk '{print $1}')"

current_pkgver=''
current_pkgrel=''
current_sha256_x64=''
current_sha256_arm64=''
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_sha256_x64="$(awk -F"'" '/^sha256sums_x86_64=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_sha256_arm64="$(awk -F"'" '/^sha256sums_aarch64=/ {print $2; exit}' "${PKGBUILD_PATH}")"
fi

if [[ "${current_pkgver}" == "${pkgver}" \
  && "${current_sha256_x64}" == "${sha256_x64}" \
  && "${current_sha256_arm64}" == "${sha256_arm64}" \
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
# AtomCode 是 MIT 开源项目，官方发的是预编译二进制（源码也能自己编），
# 按 docs/aur-packaging-rules.md 第 1 节，预编译产物加 -bin 后缀。
#
# 官方安装脚本把二进制放进 /usr/local/bin 或 ~/.local/bin，并改写 PATH；
# 本包直接装到 /usr/bin/atomcode，由 pacman 管理。
#
# 官方发布版包含闭源请求签名，能通过 \`/login\` 领取 CodingPlan 免费模型；
# 自己编出来的二进制没有这部分，只能接自己的 API provider。

pkgname=atomcode-bin
_pkgname=atomcode
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Open-source terminal AI coding agent: connect any LLM, edit code, run commands, verify changes (official prebuilt build)'
arch=('x86_64' 'aarch64')
url='https://atomcode.atomgit.com/'
license=('MIT')
depends=('glibc')
optdepends=(
  'git: git features and /review on git diffs'
  'openssh: git operations over SSH'
)
options=('!strip' '!debug')
_base_url="${DOWNLOAD_BASE}"
source=("LICENSE-\${pkgver}::https://raw.atomgit.com/atomgit_atomcode/atomcode/raw/v\${pkgver}/LICENSE")
source_x86_64=("\${_pkgname}-v\${pkgver}-linux-x64.tar.gz::\${_base_url}/v\${pkgver}/\${_pkgname}-v\${pkgver}-linux-x64.tar.gz")
source_aarch64=("\${_pkgname}-v\${pkgver}-linux-arm64.tar.gz::\${_base_url}/v\${pkgver}/\${_pkgname}-v\${pkgver}-linux-arm64.tar.gz")
noextract=(
  "\${_pkgname}-v\${pkgver}-linux-x64.tar.gz"
  "\${_pkgname}-v\${pkgver}-linux-arm64.tar.gz"
)
sha256sums=('${license_sha256}')
sha256sums_x86_64=('${sha256_x64}')
sha256sums_aarch64=('${sha256_arm64}')

package() {
  local _archive _arch _workdir

  case "\${CARCH}" in
    x86_64) _arch='x64' ;;
    aarch64) _arch='arm64' ;;
    *)
      printf 'unsupported architecture: %s\n' "\${CARCH}" >&2
      return 1
      ;;
  esac

  # 压缩包里只有一个 atomcode 二进制，解到临时目录后按需使用
  _archive="\${srcdir}/\${_pkgname}-v\${pkgver}-linux-\${_arch}.tar.gz"
  _workdir="\$(mktemp -d)"
  trap 'rm -rf "\${_workdir}"' EXIT
  bsdtar -C "\${_workdir}" -xf "\${_archive}"
  chmod 0755 "\${_workdir}/\${_pkgname}"

  install -Dm755 "\${_workdir}/\${_pkgname}" "\${pkgdir}/usr/bin/\${_pkgname}"

  # 补全脚本由二进制自己生成；交叉编译时二进制在本机跑不起来，跳过即可
  if "\${_workdir}/\${_pkgname}" completion bash >/dev/null 2>&1; then
    install -Dm644 <("\${_workdir}/\${_pkgname}" completion bash) \\
      "\${pkgdir}/usr/share/bash-completion/completions/\${_pkgname}"
    install -Dm644 <("\${_workdir}/\${_pkgname}" completion zsh) \\
      "\${pkgdir}/usr/share/zsh/site-functions/_\${_pkgname}"
    install -Dm644 <("\${_workdir}/\${_pkgname}" completion fish) \\
      "\${pkgdir}/usr/share/fish/vendor_completions.d/\${_pkgname}.fish"
  else
    printf 'skipping shell completions: the prebuilt binary does not run on this host\n' >&2
  fi

  install -Dm644 "\${srcdir}/LICENSE-\${pkgver}" \\
    "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE"
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s\n' "${pkgver}"
