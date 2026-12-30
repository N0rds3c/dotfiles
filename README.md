# Omamac

An Omarchy- and GNOME-style setup for macOS:

- **Windows:** automatic tiling by Hammerspoon (`config/hammerspoon/tiling.lua`): up to
  three columns of one or two windows per desktop, so nothing overlaps. A seventh
  window moves to the next desktop. Drag a window and an outline shows where it
  will land. Native macOS desktops (Spaces) and the regular menu bar. Screens
  narrower than 2200 points get two columns.
- **Shortcuts:** Hammerspoon, on the Super key. Super is macOS's Option key, so an
  Apple (Mac-layout) keyboard needs no remapping: Option is Super and Cmd is Command.
  On a Windows-layout keyboard (the Keychron K2) the installer swaps Option and
  Command for that keyboard only, so Win is Super and Alt is Command. They work on
  Bluetooth keyboards too. Super+K shows them all in an overlay.
- **Switching:** pushing the mouse into the top-right corner opens Mission Control (not
  while dragging a window). Cmd+Tab is the normal macOS app switcher.
- **Security:** Hammerspoon is the only app with the Accessibility permission. Its config
  is kept locked and does not reload by itself: run `omamac-config unlock`, edit,
  `omamac-config lock`, then press Super+Ctrl+R.
- **Menu bar:** Stats (CPU, memory, network, with its remote feature off). The macOS
  clock shows the weekday and date.
- **Utilities:** Super+Ctrl+V clipboard history (Apple's own, in Spotlight), Super+Ctrl+E emoji,
  Super+Ctrl+I keep awake, Super+Shift+P for a region screenshot (also F13 or Print
  Screen, where the keyboard has one).
- **Terminal:** Tokyo Night Ghostty with CaskaydiaMono Nerd Font, plus the usual
  command-line tools.

The main keys: Super+Return opens a terminal, Super+A shows all apps,
Super+Shift+arrows moves a window between columns, Super+1..9 switches desktops,
Super+Tab goes to the next desktop (wrapping round), and Super+J switches a
window between side by side and stacked.

## Set up a new Mac

The repo is public, so no GitHub sign-in is needed: this works on any Mac,
whichever GitHub account (if any) is signed in there.

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
git clone https://github.com/N0rds3c/dotfiles ~/dotfiles
bash ~/dotfiles/install.sh
```

Or the same steps as a single paste, which stops if any step fails:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" && git clone https://github.com/N0rds3c/dotfiles ~/dotfiles && bash ~/dotfiles/install.sh
```

Homebrew's installer goes first because it also installs Apple's Command Line
Tools, which is where `git` comes from on a new Mac.

That installs everything: the setup itself, the everyday apps and tools listed in
`Brewfile` (Cursor, Chrome, Slack, Spotify, the Proton apps, Grok Bot, AWS, Docker
and so on, plus Speedtest and Hand Mirror from the App Store), and the developer
toolchains (Node, Python and Bun through mise, Rust with nightly, cargo-fuzz and
wasm-pack, Terraform, Claude Code, and the Cursor extensions). Sign in to the App
Store first so the App Store apps can install. Add `--no-apps` for the setup only.

### Intel Macs

Homebrew's installer refuses Intel Macs and Homebrew no longer builds command-line
tools for them, so the new-Mac commands above stop with "only supported on Apple
Silicon". On an Intel Mac, install Apple's Command Line Tools first and wait for
that to finish:

```bash
xcode-select --install
```

Then:

```bash
git clone https://github.com/N0rds3c/dotfiles ~/dotfiles && bash ~/dotfiles/install.sh
```

`install.sh` asks the hardware which chip the Mac has. On Intel it:

- sets Homebrew up by hand in `/usr/local` and uses it for the apps only
- gets the command-line tools from mise, which downloads ready-made Intel versions
- compiles the few with no Intel download (eza, delta, cargo-deny) with cargo,
  which takes a while
- leaves out what can't be installed there from a script: Raycast (Apple silicon
  only), the App Store apps and docker-buildx. btop is tried and may not install.
  Without Raycast, Super+Space opens Spotlight and Super+Ctrl+E the macOS emoji picker.

Homebrew plans to stop running on Intel Macs in or after September 2027; the apps
part of this will need another way by then.

The installer is safe to run more than once. Config that already matches the repo
is left alone; anything it does replace is moved to `~/.omamac-backup-<date>` first. To see whether this Mac has drifted from the repo
without changing anything:

```bash
bash ~/dotfiles/install.sh --check
```

## Save changes from this Mac

```bash
dotfiles-sync
```

It saves into the folder `install.sh` was last run from, so the repo does not
have to be at `~/dotfiles`.

Saving commits on any Mac, but only a Mac signed in to GitHub as the repo's owner
can push. Elsewhere it says the push failed and keeps the commit locally.

Issues are turned off for this repo, and only the owner can open pull requests.

## What's here

| Path | Goes to |
|---|---|
| `zshrc` | `~/.zshrc` |
| `config/` | `~/.config/` (ghostty, nvim, tmux, hammerspoon) |
| `bin/` | `~/.local/bin/` |
| `install.sh` | the installer |
| `Brewfile` | everyday apps and tools, installed by `install.sh` unless run with `--no-apps` |
