# tokedex-bin

`tokedex-bin` packages the gateway of
[Tokedex](https://github.com/ArtificialAnalysis/Tokedex) for Arch Linux.

Tokedex is the open-source router and token management gateway from
[Artificial Analysis](https://artificialanalysis.ai). It puts one OpenAI- and
Anthropic-compatible endpoint in front of many model providers, and adds a
dashboard for usage, cost and traces, spend budgets and team workspaces, and
retries and fallback between models.

Upstream ships the gateway only as a Docker image. This package takes the
application out of the official image (`tokedex/gateway` on Docker Hub),
checks it against the checksums pinned in the PKGBUILD, and runs it on the
system Node.js. Docker is needed neither to build nor to run the package. The
management CLI `tdx` and the SDKs are not part of this package: install them
from npm, PyPI or crates.io as the upstream documentation describes.

## Install

With `paru`:

```bash
paru -S tokedex-bin
```

With `yay`:

```bash
yay -S tokedex-bin
```

Manual install from this repository:

```bash
cd packages/tokedex-bin
makepkg -si
```

## Usage

```bash
tokedex-gateway                        # first run: setup wizard, then serve
tokedex-gateway --quickstart           # skip the wizard, start with a generated master key
tokedex-gateway --config gateway.yaml  # declarative mode: serves, no control plane
tokedex-gateway --help                 # the command list
```

The gateway listens on `http://127.0.0.1:4000`. With `--quickstart`, a first
run without `TOKEDEX_MASTER_KEY` generates a master key, saves it to
`~/.tokedex/master-key` and prints it in the terminal; when a clipboard tool
such as `wl-copy` or `xclip` is installed, it also puts the key on the
clipboard, replacing what was there. Open the address, sign in with the master
key and follow **Quick start** on **Home** to connect a provider and send a
first request. See the
[gateway quickstart](https://tokedex.artificialanalysis.ai/gateway/quickstart).

## Notes

- The package installs the image's `/app` (`dist` and `node_modules`) under
  `/opt/tokedex-bin` and provides `/usr/bin/tokedex-gateway`, a launcher
  that runs `dist/cli.js` with `/usr/bin/node`. The command name is the one
  upstream declares in the gateway's `package.json`.
- The application is plain JavaScript with no native modules. It needs Node.js
  `^22.23.4 || ^24.22.1 || ^26.12.1`, as upstream declares, so the package
  depends on `nodejs>=22.23.4`.
- `x86_64` and `aarch64` are built from upstream's `linux/amd64` and
  `linux/arm64` images.
- Building the package downloads about 11 MB from Docker Hub: the application
  layer of the current architecture, plus two small manifests
  (`auth.docker.io` and `registry-1.docker.io`). `curl` reads the usual
  `https_proxy` environment variables.
- Config, SQLite databases, saved provider credentials and the master key live
  in `~/.tokedex`, outside the package. Without `TOKEDEX_DATABASE_URL` and
  `TOKEDEX_REDIS_URL` the gateway keeps its state in these local files.
- The package ships no systemd unit and creates no system user. Upstream's
  non-container mode runs as the user who starts it.
- One symlink under `node_modules/.pnpm` points at a path that exists only in
  upstream's build container, so it is dangling after install. The official
  image contains the same dangling symlink.
