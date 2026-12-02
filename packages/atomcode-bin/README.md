# atomcode-bin

`atomcode-bin` packages the official Linux builds of
[AtomCode](https://atomgit.com/atomgit_atomcode/atomcode) for Arch Linux.

AtomCode is an open-source terminal AI coding agent written in Rust. It behaves
like a full coding agent: it reads and edits files in a chosen directory, runs
commands, and verifies its own changes. It talks to OpenAI-compatible providers,
so you can use it with your own API endpoint, or log in with an AtomGit account.

## Install

With `paru`:

```bash
paru -S atomcode-bin
```

With `yay`:

```bash
yay -S atomcode-bin
```

Manual install from this repository:

```bash
cd packages/atomcode-bin
makepkg -si
```

## Usage

```bash
atomcode                             # start the interactive TUI
atomcode -p "总结这个仓库的结构"      # single-shot prompt
atomcode --continue                  # resume the previous session
atomcode completion bash             # print a completion script
```

Run `atomcode --help` for the full command list, or open the TUI and press `/`
for slash commands.

## Notes

- The package installs the official tarball's `atomcode` binary as
  `/usr/bin/atomcode`. Shell completions for Bash, Zsh and Fish are generated
  at build time by the binary itself.
- The official binary bundles its own runtime and only needs `glibc`.
- Upstream publishes source code too. Per the AUR naming rules, a package that
  ships upstream's prebuilt deliverables uses the `-bin` suffix, hence the
  package name.
- The official builds carry a closed-source request signer, so `/login` can
  claim the free CodingPlan models. Binary built from source lacks it, but
  connecting your own provider under `providers.*` in
  `~/.atomcode/config.toml` works the same.
- Login state, sessions and logs live in `~/.atomcode`, outside the package.
- Avoid `atomcode upgrade` and the `/upgrade` slash command. They replace a
  binary that pacman owns and are not tracked by the package manager; update
  with `pacman -Syu` instead.
- Telemetry is enabled by default; `atomcode telemetry disable` turns it off.
