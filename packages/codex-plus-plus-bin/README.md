# codex-plus-plus-bin

`codex-plus-plus-bin` repackages the official prebuilt Linux releases of
[Codex++](https://github.com/BigPizzaV3/CodexPlusPlus) for Arch Linux on
x86_64 and aarch64.

Codex++ is an open-source (AGPL-3.0-only) unified desktop manager and local
gateway for AI coding agents such as Codex, Claude Code, Claude Desktop, and
others, built on an everything-is-an-extension architecture.

## Install

With `paru`:

```bash
paru -S codex-plus-plus-bin
```

With `yay`:

```bash
yay -S codex-plus-plus-bin
```

Manual install from AUR:

```bash
git clone https://aur.archlinux.org/codex-plus-plus-bin.git
cd codex-plus-plus-bin
makepkg -si
```

## Launch

Start **Codex++** from the application menu, or run:

```bash
codex-plus-plus
```

## Notes

- On `x86_64`, this package repackages upstream's Arch Linux build
  (`CodexPlusPlus-<ver>-linux-x86_64.pkg.tar.zst`).
- On `aarch64`, this package repackages upstream's Linux ARM64 `.deb` build
  (`CodexPlusPlus-<ver>-linux-arm64.deb`).
- The legacy `codex-plus-plus` package (1.2.x manual injection bridge for
  `chatgpt-desktop`) is now a transitional package pointing to
  `codex-plus-plus-bin`.
