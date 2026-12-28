#!/usr/bin/env bash

# 试构建：在临时副本里对指定包跑一遍 makepkg，发布到 AUR 之前确认 PKGBUILD 还能打出包来。
# 用法：build-packages.sh [--print-deps] PACKAGE...
#   默认逐个构建，有失败就以非 0 退出，并打印失败那次的日志末尾；
#   --print-deps 只输出这些包在 x86_64 上构建和运行要用的依赖（depends / makedepends / checkdepends），交给 root 去装。
#   运行时依赖也要装：makepkg 打包前会查运行时依赖（Checking runtime dependencies），
#   少装一样都会让构建停在 Could not resolve all dependencies。

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

# 单个包的构建时限（秒）：下载卡住时不让整个任务一直等下去。
BUILD_TIMEOUT="${BUILD_TIMEOUT:-1800}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'missing dependency: %s\n' "$1" >&2
    exit 1
  fi
}

require_command grep
require_command makepkg
require_command tar
require_command timeout

# 用 makepkg 解析 PKGBUILD，输出 .SRCINFO 格式的内容。依赖和架构都从这里读，和实际构建看到的一致。
# makepkg 不允许以 root 运行，所以这个脚本要以普通用户执行。
srcinfo_of() {
  local package_dir="$1"

  (
    cd "${package_dir}"
    makepkg --printsrcinfo
  )
}

print_build_deps() {
  local package_dir="$1"

  srcinfo_of "${package_dir}" \
    | sed -n -E 's/^[[:space:]]*(depends|makedepends|checkdepends)(_x86_64)?[[:space:]]*=[[:space:]]*//p'
}

build_package() {
  local package="$1"
  local package_dir="${REPO_ROOT}/packages/${package}"
  local build_dir="${WORK_DIR}/${package}"
  local log_file="${build_dir}/build.log"
  local srcinfo
  local status=0

  if [[ ! -f "${package_dir}/PKGBUILD" ]]; then
    printf 'missing package files: %s\n' "${package}" >&2
    return 1
  fi

  # 这个函数是在 “build_package ... || fail=1” 里调用的，set -e 在函数体内不生效，出错要显式返回。
  if ! srcinfo="$(srcinfo_of "${package_dir}")"; then
    printf 'failed to parse %s\n' "${package_dir}/PKGBUILD" >&2
    return 1
  fi

  # 只能在别的架构上构建的包在这里没法验证，按通过处理，和加这一步之前的行为一致。
  if ! grep -Eq '^[[:space:]]*arch[[:space:]]*=[[:space:]]*(x86_64|any)[[:space:]]*$' <<<"${srcinfo}"; then
    printf 'skipping %s: not buildable on x86_64\n' "${package}"
    return 0
  fi

  # 在临时副本里构建：下载的源码和打出来的包不会留在仓库目录里，也就不会被后面的 git add 带进提交。
  if ! (
    mkdir -p "${build_dir}" &&
      cd "${package_dir}" &&
      { tar --exclude=./src --exclude=./pkg -cf - . | tar -xf - -C "${build_dir}"; }
  ); then
    printf 'failed to copy %s\n' "${package_dir}" >&2
    return 1
  fi

  printf 'building %s\n' "${package}"
  (cd "${build_dir}" && timeout "${BUILD_TIMEOUT}" makepkg --force >"${log_file}" 2>&1) || status=$?

  if [[ "${status}" -eq 0 ]]; then
    printf 'built %s\n' "${package}"
    return 0
  fi

  if [[ "${status}" -eq 124 ]]; then
    printf 'failed build %s: timed out after %s seconds\n' "${package}" "${BUILD_TIMEOUT}" >&2
  else
    printf 'failed build %s\n' "${package}" >&2
  fi
  if [[ -f "${log_file}" ]]; then
    tail -n 40 "${log_file}" >&2
  fi
  return 1
}

if [[ "${1:-}" == "--print-deps" ]]; then
  shift
  if [[ "$#" -eq 0 ]]; then
    printf 'usage: %s [--print-deps] PACKAGE...\n' "${0##*/}" >&2
    exit 2
  fi

  for package in "$@"; do
    print_build_deps "${REPO_ROOT}/packages/${package}"
  done
  exit 0
fi

if [[ "$#" -eq 0 ]]; then
  printf 'usage: %s [--print-deps] PACKAGE...\n' "${0##*/}" >&2
  exit 2
fi

fail=0
for package in "$@"; do
  build_package "${package}" || fail=1
done
exit "${fail}"
