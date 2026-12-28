#!/usr/bin/env bash
# 更新 bongocat-bin：查 GitHub Release 最新版本号和 linux-x64 产物的 sha256，
# 改写 PKGBUILD 里的 pkgver、pkgrel、sha256sums_x86_64，再重新生成 .SRCINFO。
# pkgrel 判定：版本和校验值都没变就保持原值；同一版本的产物换了内容就 +1；
# 版本变了就回到 1。

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
REPO="vladelaina/BongoCat"

require_command() {
  command -v "$1" >/dev/null 2>&1 || {
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  }
}

require_command awk
require_command curl
require_command jq
require_command makepkg
require_command sha256sum

curl_retry() {
  curl \
    --fail \
    --location \
    --show-error \
    --silent \
    --retry 6 \
    --retry-delay 5 \
    --retry-max-time 180 \
    --retry-connrefused \
    --connect-timeout 20 \
    "$@"
}

curl_headers=(
  -H 'Accept: application/vnd.github+json'
  -H 'X-GitHub-Api-Version: 2022-11-28'
)

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

latest_release_tag() {
  # GitHub API 限流时的兜底：跟 releases/latest 的重定向拿标签名
  local headers

  headers="$(curl -fsSLI "https://github.com/${REPO}/releases/latest")"
  printf '%s\n' "${headers}" | sed -nE 's|^[Ll]ocation: .*/releases/tag/([^[:space:]\r]+).*|\1|p' | tail -n1
}

# 探测 GitHub API 一次、失败不声张：没带 token 时会被限流返回 403，
# 直接静默换重定向方式取标签，不把重试的报错刷给用户
release_json=""
if release_json="$(curl --fail --location --silent --connect-timeout 20 \
  "${curl_headers[@]}" "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null)"; then
  tag_name="$(printf '%s\n' "${release_json}" | jq -r '.tag_name')"
else
  release_json=""
  tag_name="$(latest_release_tag)"
fi

pkgver="${tag_name#v}"

if [[ -z "${tag_name}" || -z "${pkgver}" || "${tag_name}" == "${pkgver}" ]]; then
  printf 'failed to resolve latest release tag\n' >&2
  exit 1
fi

asset_name="BongoCat-${pkgver}-linux-x64.tar.gz"

if [[ -n "${release_json}" ]]; then
  asset_url="$(printf '%s\n' "${release_json}" | jq -r --arg name "${asset_name}" \
    '.assets[] | select(.name == $name) | .browser_download_url' | head -n1)"
fi
if [[ -z "${asset_url:-}" || "${asset_url}" == "null" ]]; then
  asset_url="https://github.com/${REPO}/releases/download/${tag_name}/${asset_name}"
fi

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

curl_retry "${asset_url}" -o "${tmpdir}/${asset_name}"
source_sha256="$(sha256sum "${tmpdir}/${asset_name}" | awk '{print $1}')"

current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
current_sha256="$(awk -F"'" '/^sha256sums_x86_64=/ {print $2; exit}' "${PKGBUILD_PATH}")"

if [[ "${current_pkgver}" == "${pkgver}" &&
      "${current_pkgrel}" =~ ^[0-9]+$ &&
      "${current_sha256}" == "${source_sha256}" ]]; then
  pkgrel="${current_pkgrel}"
elif [[ "${current_pkgver}" == "${pkgver}" &&
        "${current_pkgrel}" =~ ^[0-9]+$ &&
        "${current_sha256}" =~ ^[0-9a-f]{64}$ ]]; then
  pkgrel="$((current_pkgrel + 1))"
else
  pkgrel=1
fi

sed -i \
  -e "s/^pkgver=.*/pkgver=${pkgver}/" \
  -e "s/^pkgrel=.*/pkgrel=${pkgrel}/" \
  -e "s/^sha256sums_x86_64=.*/sha256sums_x86_64=('${source_sha256}')/" \
  "${PKGBUILD_PATH}"

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s-%s\n' "${pkgver}" "${pkgrel}"
