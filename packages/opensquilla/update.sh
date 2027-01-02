#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
RELEASES_URL="${RELEASES_URL:-https://api.github.com/repos/TokenRhythm/opensquilla/releases/latest}"
RELEASE_LATEST_URL="${RELEASE_LATEST_URL:-https://github.com/TokenRhythm/opensquilla/releases/latest}"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command curl
require_command jq
require_command awk
require_command makepkg
require_command sha256sum

is_sha256() { # 判断参数是否为 64 位十六进制的 sha256 校验值
  [[ "$1" =~ ^[0-9a-f]{64}$ ]]
}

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
  local headers

  headers="$(curl -fsSLI --retry 3 --retry-delay 2 --retry-connrefused --connect-timeout 20 "${RELEASE_LATEST_URL}")"
  printf '%s\n' "${headers}" | sed -nE 's|^[Ll]ocation: .*/releases/tag/([^[:space:]\r]+).*|\1|p' | tail -n1
}

# 探测 GitHub API 一次；没带 token 被限流返回 403 时不反复重试，改读 releases/latest 跳转地址取标签并下载计算校验值
release_json=""
dmg_sha256=""
whl_sha256=""
if release_json="$(curl --fail --location --silent --connect-timeout 20 \
  "${curl_headers[@]}" "${RELEASES_URL}" 2>/dev/null)"; then
  tag_name="$(printf '%s\n' "${release_json}" | jq -r '.tag_name')"
  pkgver="${tag_name#v}"
  dmg_sha256="$(printf '%s\n' "${release_json}" | jq -r --arg pkgver "${pkgver}" '[.assets[] | select(.name == ("OpenSquilla-" + $pkgver + "-mac-arm64.dmg"))][0].digest // "" | sub("^sha256:"; "")')"
  whl_sha256="$(printf '%s\n' "${release_json}" | jq -r --arg pkgver "${pkgver}" '[.assets[] | select(.name == ("opensquilla-" + $pkgver + "-py3-none-any.whl"))][0].digest // "" | sub("^sha256:"; "")')"
else
  release_json=""
  tag_name="$(latest_release_tag)"
  pkgver="${tag_name#v}"
fi

if [[ -n "${tag_name}" && "${tag_name}" != "null" && -n "${pkgver}" ]] &&
     { ! is_sha256 "${dmg_sha256}" || ! is_sha256 "${whl_sha256}"; }; then
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "${tmpdir}"' EXIT
  if ! is_sha256 "${dmg_sha256}"; then
    dmg_name="OpenSquilla-${pkgver}-mac-arm64.dmg"
    curl_retry "https://github.com/TokenRhythm/opensquilla/releases/download/${tag_name}/${dmg_name}" \
      -o "${tmpdir}/${dmg_name}"
    dmg_sha256="$(sha256sum "${tmpdir}/${dmg_name}" | awk '{print $1}')"
  fi
  if ! is_sha256 "${whl_sha256}"; then
    whl_name="opensquilla-${pkgver}-py3-none-any.whl"
    curl_retry "https://github.com/TokenRhythm/opensquilla/releases/download/${tag_name}/${whl_name}" \
      -o "${tmpdir}/${whl_name}"
    whl_sha256="$(sha256sum "${tmpdir}/${whl_name}" | awk '{print $1}')"
  fi
fi

if [[ -z "${pkgver}" ]] ||
     ! is_sha256 "${dmg_sha256}" ||
     ! is_sha256 "${whl_sha256}"; then
  printf 'failed to resolve latest OpenSquilla macOS release metadata\n' >&2
  exit 1
fi

current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
current_dmg_sha256="$(awk -F"'" '$2 ~ /^[0-9a-f]{64}$/ { count++; if (count == 1) { print $2; exit } }' "${PKGBUILD_PATH}")"
current_whl_sha256="$(awk -F"'" '$2 ~ /^[0-9a-f]{64}$/ { count++; if (count == 2) { print $2; exit } }' "${PKGBUILD_PATH}")"

# 两个旧校验值同时是 sed 的替换锚点：提取失败、格式异常、两值相同（锚点退化）都直接报错退出
if ! is_sha256 "${current_dmg_sha256}" ||
     ! is_sha256 "${current_whl_sha256}" ||
     [[ "${current_dmg_sha256}" == "${current_whl_sha256}" ]]; then
  printf 'failed to locate distinct sha256 values in %s\n' "${PKGBUILD_PATH}" >&2
  exit 1
fi

if [[ "${current_pkgver}" == "${pkgver}" &&
      "${current_pkgrel}" =~ ^[0-9]+$ &&
      "${current_dmg_sha256}" == "${dmg_sha256}" &&
      "${current_whl_sha256}" == "${whl_sha256}" ]]; then
  pkgrel="${current_pkgrel}"
elif [[ "${current_pkgver}" == "${pkgver}" && "${current_pkgrel}" =~ ^[0-9]+$ ]]; then
  pkgrel="$((current_pkgrel + 1))"
else
  pkgrel=1
fi

sed -i \
  -e "s/^pkgver=.*/pkgver=${pkgver}/" \
  -e "s/^pkgrel=.*/pkgrel=${pkgrel}/" \
  -e "s/${current_dmg_sha256}/${dmg_sha256}/" \
  -e "s/${current_whl_sha256}/${whl_sha256}/" \
  "${PKGBUILD_PATH}"

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s-%s\n' "${pkgver}" "${pkgrel}"
