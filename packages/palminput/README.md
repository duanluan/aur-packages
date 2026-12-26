# palminput

`palminput` repackages the official PalmInput Linux release (手心输入法)
for Arch Linux. PalmInput is 360's Chinese input method; the Linux build ships
as an Ubuntu 22.04 amd64 `.deb` and integrates with Fcitx5. It is proprietary
freeware with no published source code.

The package has no `-bin` suffix: PalmInput is closed-source and no source
build is possible, so the non-free naming rule says not to reserve a `-bin`
name.

## Install

With `paru`:

```bash
paru -S palminput
```

With `yay`:

```bash
yay -S palminput
```

Manual install from this repository:

```bash
cd packages/palminput
makepkg -si
```

## Notes

- Source is the versioned official deb:
  `https://inputpc.qftcdn.com/installer/new/linux/PalmInput-5.0.0.8540-ubuntu-22.04-amd64.deb`
- The deb installs the runtime to `/opt/palminput`, the Fcitx5 addon to
  `/usr/lib/fcitx5/libpalminput_ime.so`, and the input method configuration to
  `/usr/share/fcitx5`. The package adds `/usr/bin/palminput` as a launcher for
  the settings app.
- After installing, enable “手心输入法” in the Fcitx5 input method
  configuration. The package enables `palminput.service` and
  `palminput-host.service` for all users; log out and back in (or start them
  with `systemctl --user`) for the current session.
- The in-app updater uses `apt`/`dpkg` and cannot install updates on Arch;
  update through this package instead.
- `libcurl-gnutls` is pulled in as a runtime dependency because the bundled
  `libradar_sdk.so` links against it.
- The former `palminput-bin` package is now a transitional package that
  depends on `palminput`.
