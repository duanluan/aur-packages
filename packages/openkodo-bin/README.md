# openkodo-bin

`openkodo-bin` packages the official Linux build of
[OpenKodo Code](https://openkodo.dev/) for Arch Linux.

OpenKodo Code is an agent IDE for the OpenKodo subscription (an MIT-licensed
fork of Orca). It ships as an Electron app that bundles its own runtime plus
the agent tooling it needs (bundled Node, ripgrep, an agent browser, and the
CLI).

## Install

With `paru`:

```bash
paru -S openkodo-bin
```

With `yay`:

```bash
yay -S openkodo-bin
```

Manual install from this repository:

```bash
cd packages/openkodo-bin
makepkg -si
```

## Usage

```bash
openkodo          # launch the IDE (also in your application launcher)
openkodo-ide      # bundled CLI companion
```

The app lands in `/opt/OpenKodo`, mirroring upstream's own deb/rpm layout:
`/usr/bin/openkodo` opens the IDE, and `/usr/bin/openkodo-ide` links to the
bundled CLI shim under `resources/bin/` — the same shim the in-app CLI
installer registers for the user. The desktop entry (icon, StartupWMClass,
MIME registrations) follows upstream's `electron-builder.config.cjs`.

## Notes

- Upstream is an early beta: builds are unsigned and Linux is x64-only for
  now. `chrome-sandbox` keeps its setuid bit so the sandbox also works on
  hosts without unprivileged user namespaces.
- Optional agent features pull in extra packages (see `optdepends`):
  computer-use automation wants `python`, `python-gobject`, `xdotool` and
  `xclip`; the headless `openkodo serve` mode wants `xorg-server-xvfb`.
- Update with `pacman -Syu`. This repository's daily job follows upstream
  releases and republishes the package.
- Upstream publishes full source; per the AUR naming rules, a package that
  ships upstream's prebuilt deliverables uses the `-bin` suffix.
