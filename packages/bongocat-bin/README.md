# bongocat-bin

`bongocat-bin` packages [BongoCat](https://github.com/vladelaina/BongoCat) for
Arch Linux.

BongoCat is an interactive desktop pet: a cat that sits on your desktop and
reacts to your keyboard and mouse input. It renders Live2D models on a small
C core (SDL3 and OpenGL), ships a built-in model, and lets you import your own
models and tune shortcuts and behaviors in its settings window.

This package installs the official prebuilt Linux build from the upstream
GitHub release. Upstream publishes `x86_64` only, so this package is `x86_64`
only.

> [!NOTE]
> Upstream has announced that this open-source BongoCat is discontinued and
> continues as [vlaina](https://store.steampowered.com/app/5438180), a
> closed-source paid app on Steam. v1.15.0 is the last open-source release.

## Install

With `paru`:


```bash
paru -S bongocat-bin
```


With `yay`:


```bash
yay -S bongocat-bin
```


Manual install from this repository:


```bash
cd packages/bongocat-bin
makepkg -si
```


## Usage


```bash
bongocat        # start the desktop pet
```


The pet also appears in the application menu as **BongoCat**.

## Notes
- package installs the official tarball (binary and `assets/`) under
`/opt/bongocat-bin`, and `/usr/bin/bongocat` is a symlink to the binary. the
binary resolves its assets relative to its own real path, so the symlink and
the current working directory do not matter.
- settings live in `~/.config/bongocat` (`settings.json`), imported models in
`~/.local/share/bongocat/models`, cache and state in `~/.cache/bongocat` and
`~/.local/state/bongocat`. outside package.
- the Linux build links against the X11 libraries. on Wayland sessions it runs
through XWayland.
- package name `bongocat-bin` is the upstream repository name (`BongoCat`)
lowercased, and it declares no `provides`/`conflicts`: the AUR names `bongo-cat`
(ayangweb/BongoCat, a different project) and `bongocat` (wayland-bongocat) belong
to unrelated projects.
- upstream ships no other Linux architectures, so the package is `x86_64` only.
