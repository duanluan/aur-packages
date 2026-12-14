#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD_PATH="${SCRIPT_DIR}/PKGBUILD"
SRCINFO_PATH="${SCRIPT_DIR}/.SRCINFO"
# 官方 GitHub releases：tag 形如 v0.1.1，Docker Hub 上的 tag 是去掉 v 的版本号
RELEASE_API='https://api.github.com/repos/ArtificialAnalysis/Tokedex/releases/latest'
# 上游只发布网关镜像，本包装的是镜像里 /app 所在的那一层
IMAGE='tokedex/gateway'
REGISTRY='https://registry-1.docker.io/v2'
TOKEN_URL="https://auth.docker.io/token?service=registry.docker.io&scope=repository:${IMAGE}:pull"
ACCEPT='application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'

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
require_command sha256sum
require_command tar

curl_flags=(-fsSL --retry 5 --retry-all-errors --max-time 600)
curl_headers=(-H 'Accept: application/vnd.github+json')

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_headers+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

tmpdir="$(mktemp -d)"
trap 'rm -rf "${tmpdir}"' EXIT

sha256_of() {
  sha256sum "$1" | awk '{print $1}'
}

release_json="$(curl "${curl_flags[@]}" "${curl_headers[@]}" "${RELEASE_API}")"
release_tag="$(printf '%s\n' "${release_json}" | jq -r '.tag_name // empty')"
pkgver="${release_tag#v}"

if [[ -z "${release_tag}" || ! "${release_tag}" =~ ^v[0-9] ]] \
  || [[ ! "${pkgver}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  printf 'failed to resolve the latest stable Tokedex release tag\n' >&2
  exit 1
fi

# Docker Hub 的匿名 token 有效期 300 秒，每次运行现取
token="$(curl "${curl_flags[@]}" "${TOKEN_URL}" | jq -r '.token // empty')"
if [[ -z "${token}" ]]; then
  printf 'failed to get an anonymous Docker Hub pull token\n' >&2
  exit 1
fi
auth=(-H "Authorization: Bearer ${token}")
accept_header=(-H "Accept: ${ACCEPT}")

# tag 指向的多平台清单。它的 sha256 写进 PKGBUILD，构建时据此确认 tag 没有被改指
curl "${curl_flags[@]}" "${auth[@]}" "${accept_header[@]}" \
  "${REGISTRY}/${IMAGE}/manifests/${pkgver}" -o "${tmpdir}/index.json"
index_sha256="$(sha256_of "${tmpdir}/index.json")"

manifest_sha256_x86_64=''
manifest_sha256_aarch64=''
app_layer_sha256_x86_64=''
app_layer_sha256_aarch64=''
for arch in x86_64 aarch64; do
  case "${arch}" in
    x86_64) platform='amd64' ;;
    aarch64) platform='arm64' ;;
  esac

  # 用 jq 自己取第一个结果，不接 head：pipefail 下 head 提前退出会让 jq 收到 SIGPIPE
  manifest_digest="$(jq -r --arg platform "${platform}" \
    '[.manifests[] | select(.platform.os == "linux" and .platform.architecture == $platform) | .digest][0]' \
    "${tmpdir}/index.json")"
  if [[ ! "${manifest_digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    printf '%s:%s has no linux/%s manifest\n' "${IMAGE}" "${pkgver}" "${platform}" >&2
    exit 1
  fi

  manifest_file="${tmpdir}/manifest-${arch}.json"
  curl "${curl_flags[@]}" "${auth[@]}" "${accept_header[@]}" \
    "${REGISTRY}/${IMAGE}/manifests/${manifest_digest}" -o "${manifest_file}"
  manifest_sha256="$(sha256_of "${manifest_file}")"
  if [[ "sha256:${manifest_sha256}" != "${manifest_digest}" ]]; then
    printf '%s %s manifest: content sha256 is %s, digest says %s\n' \
      "${IMAGE}" "${platform}" "${manifest_sha256}" "${manifest_digest}" >&2
    exit 1
  fi

  # 镜像 config 的 history 里，empty_layer 不为 true 的条目按顺序对应 manifest 的 layers。
  # /app 是 Dockerfile 里一步 COPY 放进镜像的，所以只在 COPY 步骤对应的层里找
  config_digest="$(jq -r '.config.digest // empty' "${manifest_file}")"
  if [[ ! "${config_digest}" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    printf '%s %s manifest has no config digest\n' "${IMAGE}" "${platform}" >&2
    exit 1
  fi
  config_file="${tmpdir}/config-${arch}.json"
  curl "${curl_flags[@]}" "${auth[@]}" \
    "${REGISTRY}/${IMAGE}/blobs/${config_digest}" -o "${config_file}"
  mapfile -t copy_layers < <(jq -rs '
    .[0].layers as $layers
    | [.[1].history[]? | select(.empty_layer != true)] as $steps
    | range(0; $steps | length) as $i
    | select($steps[$i].created_by | startswith("COPY "))
    | $layers[$i].digest
  ' "${manifest_file}" "${config_file}")
  if [[ "${#copy_layers[@]}" -eq 0 ]]; then
    printf '%s %s: no layer comes from a COPY step\n' "${IMAGE}" "${platform}" >&2
    exit 1
  fi

  # /app 所在的层要同时满足两条：层里有网关入口 app/dist/cli.js，
  # 并且 app/package.json 的包名是 @<scope>/gateway（scope 和镜像仓库的名字相同）
  gateway_package="@${IMAGE%/*}/gateway"
  layer_sha256=''
  for layer_digest in "${copy_layers[@]}"; do
    layer_file="${tmpdir}/layer-${arch}-${layer_digest#sha256:}.tar.gz"
    curl "${curl_flags[@]}" "${auth[@]}" \
      "${REGISTRY}/${IMAGE}/blobs/${layer_digest}" -o "${layer_file}"
    candidate_sha256="$(sha256_of "${layer_file}")"
    if [[ "sha256:${candidate_sha256}" != "${layer_digest}" ]]; then
      printf '%s layer %s: content sha256 is %s\n' \
        "${IMAGE}" "${layer_digest}" "${candidate_sha256}" >&2
      exit 1
    fi

    # 文件清单先写到文件再查。不能写成 tar | grep -q：grep 一匹配就退出，
    # tar 收到 SIGPIPE，pipefail 会把这条管道判成失败。
    # 不含 /app 的层里没有 app/package.json，tar 会报错，这里要容忍
    listing_file="${tmpdir}/listing-${arch}.txt"
    tar -tzf "${layer_file}" > "${listing_file}"
    package_name="$(tar -xzOf "${layer_file}" app/package.json 2>/dev/null \
      | jq -r '.name // empty' || true)"
    if grep -qx 'app/dist/cli.js' "${listing_file}" \
      && [[ "${package_name}" == "${gateway_package}" ]]; then
      layer_sha256="${candidate_sha256}"
      break
    fi
  done
  if [[ -z "${layer_sha256}" ]]; then
    printf 'no COPY layer of %s:%s (linux/%s) contains the /app of %s\n' \
      "${IMAGE}" "${pkgver}" "${platform}" "${gateway_package}" >&2
    exit 1
  fi

  case "${arch}" in
    x86_64)
      manifest_sha256_x86_64="${manifest_sha256}"
      app_layer_sha256_x86_64="${layer_sha256}"
      ;;
    aarch64)
      manifest_sha256_aarch64="${manifest_sha256}"
      app_layer_sha256_aarch64="${layer_sha256}"
      ;;
  esac
done

# PKGBUILD 里带引号的 64 位十六进制串一共五个，按出现顺序是：
# 多平台清单、x86_64 镜像清单、aarch64 镜像清单、x86_64 的 /app 层、aarch64 的 /app 层
current_pkgver=''
current_pkgrel=''
current_sums=()
if [[ -f "${PKGBUILD_PATH}" ]]; then
  current_pkgver="$(awk -F= '/^pkgver=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  current_pkgrel="$(awk -F= '/^pkgrel=/ {print $2; exit}' "${PKGBUILD_PATH}")"
  mapfile -t current_sums < <(grep -oE "^_[a-z0-9_]+='[0-9a-f]{64}'" "${PKGBUILD_PATH}" \
    | grep -oE '[0-9a-f]{64}')
fi
current_index_sha256="${current_sums[0]:-}"
current_manifest_sha256_x86_64="${current_sums[1]:-}"
current_manifest_sha256_aarch64="${current_sums[2]:-}"
current_app_layer_sha256_x86_64="${current_sums[3]:-}"
current_app_layer_sha256_aarch64="${current_sums[4]:-}"

if [[ "${current_pkgver}" == "${pkgver}" \
  && "${current_index_sha256}" == "${index_sha256}" \
  && "${current_manifest_sha256_x86_64}" == "${manifest_sha256_x86_64}" \
  && "${current_manifest_sha256_aarch64}" == "${manifest_sha256_aarch64}" \
  && "${current_app_layer_sha256_x86_64}" == "${app_layer_sha256_x86_64}" \
  && "${current_app_layer_sha256_aarch64}" == "${app_layer_sha256_aarch64}" \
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
# Tokedex 是 MIT 开源项目。官方对网关（自托管的路由网关，带 dashboard）只发布
# Docker Hub 上的镜像：GitHub Release 没有附件，npm 上也没有网关包（上游的
# prepack 钩子禁止直接发布）。从源码构建要走完整的 pnpm 工作区（约 1180 个依赖，
# dashboard 是 Next.js 静态构建），按 docs/aur-packaging-rules.md 第 1 节，
# 用预编译产物的包加 -bin 后缀。
#
# 镜像里的 /app 只有 dist 和 node_modules，是纯 JS，没有原生模块，用系统 Node
# 就能跑，所以本包不装镜像里的 Node 运行时，只取 /app 所在的那一层。
#
# Docker Hub 取镜像层要带匿名 token，没法写进 source=() 交给 makepkg 下载，
# 所以在 prepare() 里用 curl 取三个文件：tag 对应的多平台清单、当前架构的镜像
# 清单、/app 所在的层，每一个都和下面写死的 sha256 核对过才继续。

pkgname=tokedex-bin
_pkgname=tokedex
pkgver=${pkgver}
pkgrel=${pkgrel}
pkgdesc='Self-hosted gateway for language model APIs: routing, token management and a dashboard (official prebuilt build)'
arch=('x86_64' 'aarch64')
url='https://tokedex.artificialanalysis.ai/'
license=('MIT')
# 上游 package.json 的 engines：^22.23.4 || ^24.22.1 || ^26.12.1
depends=('nodejs>=22.23.4')
makedepends=(
  'curl'
  'libarchive'
)
provides=("\${_pkgname}")
conflicts=("\${_pkgname}")
options=('!strip' '!debug')

_image='tokedex/gateway'
_registry='https://registry-1.docker.io/v2'
_token_url="https://auth.docker.io/token?service=registry.docker.io&scope=repository:\${_image}:pull"
_accept='Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'

# 下面五个值由 update.sh 从 Docker Hub 取回后改写，都是 64 位十六进制：
# tag \${pkgver} 指向的多平台清单，以及每个架构各自的镜像清单和 /app 所在的层
_index_sha256='${index_sha256}'
_manifest_sha256_x86_64='${manifest_sha256_x86_64}'
_manifest_sha256_aarch64='${manifest_sha256_aarch64}'
_app_layer_sha256_x86_64='${app_layer_sha256_x86_64}'
_app_layer_sha256_aarch64='${app_layer_sha256_aarch64}'

# 从 Docker Hub 取一个文件并核对 sha256。镜像层会被重定向到 CDN，curl 跟随重定向时
# 不会把 Authorization 头带到别的主机
_fetch_verified() {
  local expected="\$1" output="\$2"
  shift 2

  curl -fSL --retry 5 --retry-all-errors \\
    -H "Authorization: Bearer \${_token}" -o "\${output}" "\$@"
  if [[ "\$(sha256sum "\${output}" | awk '{print \$1}')" != "\${expected}" ]]; then
    printf 'sha256 mismatch for %s: expected %s\n' "\${output}" "\${expected}" >&2
    return 1
  fi
}

prepare() {
  local manifest_sha256 app_layer_sha256

  case "\${CARCH}" in
    x86_64)
      manifest_sha256="\${_manifest_sha256_x86_64}"
      app_layer_sha256="\${_app_layer_sha256_x86_64}"
      ;;
    aarch64)
      manifest_sha256="\${_manifest_sha256_aarch64}"
      app_layer_sha256="\${_app_layer_sha256_aarch64}"
      ;;
    *)
      printf 'unsupported architecture: %s\n' "\${CARCH}" >&2
      return 1
      ;;
  esac

  # 匿名拉取 token，有效期 300 秒
  _token="\$(curl -fsSL --retry 5 --retry-all-errors "\${_token_url}" \\
    | grep -oE '"token":"[^"]+"' | cut -d'"' -f4)"
  if [[ -z "\${_token}" ]]; then
    printf 'failed to get an anonymous Docker Hub pull token\n' >&2
    return 1
  fi

  # tag 指向的多平台清单：核对之后，再确认当前架构的镜像清单列在它里面
  _fetch_verified "\${_index_sha256}" "\${srcdir}/index.json" \\
    -H "\${_accept}" "\${_registry}/\${_image}/manifests/\${pkgver}"
  if ! grep -q "\${manifest_sha256}" "\${srcdir}/index.json"; then
    printf 'the manifest list of tag %s does not list the pinned %s manifest\n' \\
      "\${pkgver}" "\${CARCH}" >&2
    return 1
  fi

  # 当前架构的镜像清单：核对之后，再确认 /app 所在的层列在它里面
  _fetch_verified "\${manifest_sha256}" "\${srcdir}/manifest.json" \\
    -H "\${_accept}" "\${_registry}/\${_image}/manifests/sha256:\${manifest_sha256}"
  if ! grep -q "\${app_layer_sha256}" "\${srcdir}/manifest.json"; then
    printf 'the pinned %s manifest does not list the pinned /app layer\n' "\${CARCH}" >&2
    return 1
  fi

  # /app 所在的层。不改路径、原样解到 image/ 下：层里有两千多个硬链接和一百多个
  # 软链接，保持它们在镜像里的样子
  _fetch_verified "\${app_layer_sha256}" "\${srcdir}/app-layer.tar.gz" \\
    "\${_registry}/\${_image}/blobs/sha256:\${app_layer_sha256}"
  rm -rf "\${srcdir}/image"
  install -dm755 "\${srcdir}/image"
  bsdtar --no-same-owner -C "\${srcdir}/image" -xf "\${srcdir}/app-layer.tar.gz"
}

package() {
  local app_root="\${pkgdir}/opt/\${pkgname}"

  # 上游改了镜像布局就让构建失败，不出空包
  local required_path
  for required_path in \\
    "\${srcdir}/image/app/dist/cli.js" \\
    "\${srcdir}/image/app/dist/assets/index.html" \\
    "\${srcdir}/image/app/node_modules/hono/package.json" \\
    "\${srcdir}/image/app/LICENSE"; do
    if [[ ! -e "\${required_path}" ]]; then
      printf 'missing required upstream path: %s\n' "\${required_path}" >&2
      return 1
    fi
  done

  # 镜像里 WORKDIR /app 的内容装到 /opt/<包名>。cp -a 把同一棵目录树里的硬链接原样保留
  install -dm755 "\${app_root}"
  cp -a "\${srcdir}/image/app/." "\${app_root}/"

  find "\${app_root}" -type d -exec chmod 755 '{}' +
  find "\${app_root}" -type f -perm /111 -exec chmod 755 '{}' +
  find "\${app_root}" -type f ! -perm /111 -exec chmod 644 '{}' +

  # 启动器固定走系统 Node，命令名沿用上游 package.json 里 bin 的名字
  install -Dm755 /dev/stdin "\${pkgdir}/usr/bin/\${_pkgname}-gateway" <<'SCRIPT'
#!/bin/sh
exec /usr/bin/node /opt/tokedex-bin/dist/cli.js "\$@"
SCRIPT

  install -Dm644 "\${app_root}/LICENSE" \\
    "\${pkgdir}/usr/share/licenses/\${pkgname}/LICENSE"
}
EOF

(
  cd "${SCRIPT_DIR}"
  makepkg --printsrcinfo > "${SRCINFO_PATH}"
)

printf '%s\n' "${pkgver}"
