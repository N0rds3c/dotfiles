#!/bin/bash
# Omamac installer: rebuilds the Omarchy/GNOME-style Mac setup from this repo.
#
#   bash ~/dotfiles/install.sh            set this Mac up and install every app and
#                                         tool: the setup itself, the everyday apps
#                                         in Brewfile and the developer toolchains
#                                         (safe to run again)
#   bash ~/dotfiles/install.sh --no-apps  only the setup itself
#   bash ~/dotfiles/install.sh --check    only report what is missing or different;
#                                         changes nothing
#
# Works on Apple silicon and Intel Macs: it asks the hardware which chip it has.
#   Apple silicon: Homebrew installs everything.
#   Intel:         Homebrew no longer builds command-line tools for Intel and its
#                  installer refuses Intel Macs, so Homebrew is set up by hand and
#                  used for the apps only. The command-line tools come from mise
#                  (ready-made Intel downloads) and, for the few with no Intel
#                  download, are compiled with cargo. Apps that only exist for
#                  Apple silicon are left out.
set -u

# ---------- Which chip ----------
# Ask the hardware, not the shell: a terminal running under Rosetta says "Intel"
# on an Apple silicon Mac, and would install the Intel builds of everything.
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then
  CHIP=silicon; CHIP_NAME="Apple silicon"; BREW_HOME=/opt/homebrew
  if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = 1 ]; then
    exec arch -arm64 /bin/bash "$0" "$@"             # under Rosetta: start again natively
  fi
else
  CHIP=intel; CHIP_NAME="Intel"; BREW_HOME=/usr/local
fi

REPO="$(cd "$(dirname "$0")" && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="$HOME/.omamac-backup-$STAMP"
FAILED=()
CHECK=0
APPS=1
for arg in "$@"; do
  case "$arg" in
    --check)   CHECK=1 ;;
    --no-apps) APPS=0 ;;
    --apps)    APPS=1 ;;                 # the default now; still accepted
    *) echo "Unknown option: $arg (use --check or --no-apps)"; exit 2 ;;
  esac
done

say()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
fail() { FAILED+=("$*"); printf '    \033[1;31mfailed:\033[0m %s\n' "$*"; }

# ---------- What this setup consists of ----------
CASKS=(hammerspoon stats ghostty raycast font-caskaydia-mono-nerd-font)
# A name with slashes comes from a tap; the last part is the tool's name.
FORMULAS=(neovim lazygit lazydocker btop fastfetch starship zoxide eza fzf ripgrep bat fd mise gh tmux git-delta zsh-autosuggestions zsh-syntax-highlighting)
CONFIG_DIRS=(ghostty nvim tmux hammerspoon)          # config/<name> -> ~/.config/<name>
LOGIN_APPS=(Stats)                                   # Hammerspoon adds itself and restarts Stats
RUNNING=(Hammerspoon Stats Raycast)
# Tools earlier versions of this setup used. Left installed they would fight it.
OLD_CASKS=(aerospace amethyst karabiner-elements rectangle launchie itsycal monitorcontrol shottr alt-tab)
OLD_FORMULAS=(sketchybar borders autoraise nightlight)

# Developer toolchains, installed after the Brewfile (skipped with --no-apps)
MISE_TOOLS=(node@lts python@3.12 bun@latest)         # set as the global versions
RUST_TOOLCHAINS=(nightly)                            # besides stable, the default
RUST_TARGETS=(wasm32-unknown-unknown)
CARGO_TOOLS=(cargo-fuzz wasm-pack)
TERRAFORM_VERSION=1.9.8
NPM_GLOBALS=(@anthropic-ai/claude-code)              # installed into mise's Node
CURSOR_EXTENSIONS=(anthropic.claude-code anysphere.remote-ssh anysphere.remote-containers)
CURSOR_CLI="/Applications/Cursor.app/Contents/Resources/app/bin/cursor"
NPM_NODE="${MISE_TOOLS[0]}"

# Apps that are only made for Apple silicon: left out on an Intel Mac.
ARM_ONLY_CASKS=(raycast)
ARM_ONLY_RUNNING=(Raycast)
SKIPPED=()
# Intel only (see the top of this file): where the command-line tools come from.
CORE_MISE_TOOLS=()                                   # ready-made downloads through mise
CORE_CRATES=()                                       # compiled with cargo: crate or crate:program
OPTIONAL_FORMULAS=()                                 # tried through Homebrew; may not install
INTEL_BREWFILE='^(cask |brew "tfenv")'               # the Brewfile lines Homebrew can still do
if [ "$CHIP" = intel ]; then
  FORMULAS=(zsh-autosuggestions zsh-syntax-highlighting)   # plain scripts: Homebrew still has them
  CORE_MISE_TOOLS=(aqua:neovim/neovim lazygit lazydocker fastfetch starship zoxide fzf ripgrep bat fd gh tmux)
  CORE_CRATES=(eza git-delta:delta)
  OPTIONAL_FORMULAS=(btop)
  MISE_TOOLS+=(awscli colima docker-cli gitleaks sentry-cli)
  CARGO_TOOLS+=(cargo-deny)
  PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"     # where mise and cargo put things
  KEEP=()
  for c in "${CASKS[@]}"; do
    case " ${ARM_ONLY_CASKS[*]} " in *" $c "*) SKIPPED+=("$c") ;; *) KEEP+=("$c") ;; esac
  done
  CASKS=("${KEEP[@]}")
  KEEP=()
  for a in "${RUNNING[@]}"; do
    case " ${ARM_ONLY_RUNNING[*]} " in *" $a "*) ;; *) KEEP+=("$a") ;; esac
  done
  RUNNING=("${KEEP[@]}")
fi

# macOS and app settings: domain|key|type|value
SETTINGS=(
  "com.apple.dock|autohide|bool|true"
  "com.apple.dock|mru-spaces|bool|false"                        # desktops keep their order
  "com.apple.dock|wvous-tl-corner|int|1"                        # macOS hot corner off: Hammerspoon does it
  "com.apple.dock|wvous-tl-modifier|int|0"
  "NSGlobalDomain|KeyRepeat|int|2"
  "NSGlobalDomain|InitialKeyRepeat|int|15"
  "NSGlobalDomain|NSAutomaticWindowAnimationsEnabled|bool|false"
  "NSGlobalDomain|_HIHideMenuBar|bool|false"                    # keep the macOS menu bar showing
  "com.apple.WindowManager|EnableTilingByEdgeDrag|bool|false"   # the Hammerspoon layout handles dragging
  "com.apple.WindowManager|EnableTopTilingByEdgeDrag|bool|false"
  "org.hammerspoon.Hammerspoon|MJConfigFile|string|~/.config/hammerspoon/init.lua"
  "com.apple.menuextra.clock|IsAnalog|bool|false"               # menu bar clock: weekday, date, time with seconds
  "com.apple.menuextra.clock|ShowSeconds|bool|true"
  "com.apple.menuextra.clock|ShowAMPM|bool|true"
  "com.apple.menuextra.clock|ShowDayOfWeek|bool|true"
  "com.apple.menuextra.clock|ShowDate|int|1"
  "eu.exelban.Stats|Battery_state|bool|false"
  "eu.exelban.Stats|Remote_state|bool|false"                    # Stats' remote feature stays off
)
# Windows-layout keyboards: swap Option and Command so Win is Super (Option) and
# Alt, next to the space bar, is Command. Applies only to the keyboards listed
# here, as vendor-product ids (see: hidutil list). 13364-4387 = Keychron K2, Bluetooth.
# Apple and other Mac-layout keyboards are not listed: they need no swap.
PC_KEYBOARDS=(13364-4387)
# Option+1..9 switches to macOS Desktop 1..9 (shortcut ids 118-126; number:key code)
DESKTOP_KEYS=(1:18 2:19 3:20 4:21 5:23 6:22 7:26 8:28 9:25)
HOTKEYS="$HOME/Library/Preferences/com.apple.symbolichotkeys.plist"

# True when a config file or folder on this Mac matches the repo's copy. Files the
# apps write themselves (Neovim's plugin lock file, backups) don't count.
same_config() {  # source in repo, destination
  [ -e "$2" ] || return 1
  diff -rq -x .DS_Store -x Spoons -x '*.before-*' -x automatic_backups -x lazy-lock.json "$1" "$2" >/dev/null 2>&1
}

# Finds the Homebrew that matches the chip and puts it first on the PATH. On Apple
# silicon only the one in /opt/homebrew counts: one in /usr/local is an Intel
# Homebrew (from a Rosetta terminal or a migrated Mac) and installs Intel builds.
find_brew() {
  if [ -x "$BREW_HOME/bin/brew" ]; then
    eval "$("$BREW_HOME/bin/brew" shellenv)"
    return 0
  fi
  [ "$CHIP" = silicon ] && return 1
  command -v brew >/dev/null 2>&1
}

# Homebrew belongs to one macOS account. On a Mac with several accounts, another
# account can run what Homebrew has installed but can't install or update
# anything. Sets BREW_SHARED and the owner's name when that is the case here.
BREW_SHARED=0; BREW_OWNER=""
brew_ready() {
  PREFIX="$(brew --prefix)"
  if [ -d "$PREFIX/Cellar" ] && [ ! -w "$PREFIX/Cellar" ]; then
    BREW_SHARED=1
    BREW_OWNER="$(stat -f %Su "$PREFIX/Cellar" 2>/dev/null)"
    # tfenv keeps its Terraform versions inside Homebrew: give this account its own place
    export TFENV_CONFIG_DIR="$HOME/.config/tfenv"
  fi
  [ -d "$HOME/.config/tfenv" ] && export TFENV_CONFIG_DIR="$HOME/.config/tfenv"
  return 0
}
# Asked of the folders, not of brew: quicker, and it works when Homebrew is another account's.
have_cask()    { [ -d "$PREFIX/Caskroom/$1" ]; }
have_formula() { [ -d "$PREFIX/Cellar/${1##*/}" ]; }

# Homebrew's own installer refuses Intel Macs, so this sets it up the way its
# documentation describes for a manual install. Homebrew still runs on Intel and
# installs apps normally, but plans to stop in or after September 2027.
install_brew_intel() {
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install >/dev/null 2>&1
    echo "Apple's Command Line Tools are needed first. Finish their install in the"
    echo "window that opened, then run this again."
    exit 1
  fi
  note "Setting up Homebrew in /usr/local by hand (it will ask for your password)..."
  local d
  for d in Homebrew Cellar Caskroom Frameworks bin etc include lib opt sbin share var; do
    sudo mkdir -p "/usr/local/$d" && sudo chown "$(id -un)":admin "/usr/local/$d" || return 1
  done
  [ -d /usr/local/Homebrew/.git ] || git clone -q https://github.com/Homebrew/brew /usr/local/Homebrew || return 1
  ln -sf /usr/local/Homebrew/bin/brew /usr/local/bin/brew
}

# mise: from Homebrew on Apple silicon; on Intel from mise's own installer.
ensure_mise() {
  command -v mise >/dev/null 2>&1 && return 0
  [ "$CHIP" = intel ] || return 1
  note "installing mise"
  curl -fsSL https://mise.run | sh >/dev/null 2>&1
  command -v mise >/dev/null 2>&1
}

# mise downloads from GitHub, which limits anonymous downloads: use the GitHub
# sign-in when there is one.
use_github_login() {
  [ -n "${MISE_GITHUB_TOKEN-}${GITHUB_TOKEN-}" ] && return 0
  local gh token
  gh="$(command -v gh 2>/dev/null || mise which gh 2>/dev/null)" || return 0
  [ -n "$gh" ] || return 0
  token="$("$gh" auth token 2>/dev/null)" || return 0
  [ -n "$token" ] && export MISE_GITHUB_TOKEN="$token"
  return 0
}

# Rust with a default toolchain: rustup comes from Homebrew on Apple silicon; on
# Intel from Rust's own installer.
ensure_rust() {
  if ! command -v rustup >/dev/null 2>&1 && [ "$CHIP" = intel ]; then
    note "installing Rust (rustup)"
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --default-toolchain stable >/dev/null 2>&1
  fi
  command -v rustup >/dev/null 2>&1 || return 1
  if ! rustup toolchain list 2>/dev/null | grep -q '(.*default.*)'; then
    note "installing Rust (stable)"
    rustup default stable >/dev/null 2>&1 || return 1
  fi
}

# Installs a program with cargo unless it is already there: "crate" or "crate:program".
cargo_tool() {
  local crate="${1%%:*}" bin="${1##*:}" cargo
  if [ -x "$HOME/.cargo/bin/$bin" ]; then note "$bin already installed"; return 0; fi
  cargo="$(rustup which cargo 2>/dev/null)"
  if [ -z "$cargo" ]; then fail "cargo $crate (no Rust toolchain)"; return 0; fi
  note "installing $bin (compiles, takes a few minutes)"
  PATH="$(dirname "$cargo"):$PATH" cargo install --locked "$crate" >/dev/null 2>&1 || fail "cargo $crate"
}

# ---------- Check mode: report, change nothing ----------
if [ "$CHECK" = 1 ]; then
  PROBLEMS=0
  ok()  { printf '    ok        %s\n' "$*"; }
  bad() { PROBLEMS=$((PROBLEMS + 1)); printf '    \033[1;31mDIFFERS\033[0m   %s\n' "$*"; }

  say "This Mac"
  ok "$CHIP_NAME"
  [ ${#SKIPPED[@]} -gt 0 ] && ok "left out, Apple silicon only: ${SKIPPED[*]}"

  say "Homebrew"
  HAVE_BREW=0
  if find_brew; then
    HAVE_BREW=1; ok "found at $(brew --prefix), the right one for $CHIP_NAME"
    brew_ready
    [ "$BREW_SHARED" = 1 ] && ok "it belongs to the account '$BREW_OWNER': this account uses what is installed, and can't add to it"
  elif [ -x /usr/local/bin/brew ]; then
    bad "only an Intel Homebrew (/usr/local) is installed; this Mac needs the one in $BREW_HOME"
  else
    bad "Homebrew is not installed"
  fi

  if [ "$HAVE_BREW" = 1 ]; then
    say "Apps"
    INSTALLED_CASKS="$(brew list --cask 2>/dev/null)"
    for c in "${CASKS[@]}"; do
      echo "$INSTALLED_CASKS" | grep -qx "$c" && ok "$c" || bad "$c is not installed"
    done
    say "Command-line tools"
    INSTALLED_FORMULAS="$(brew list --formula 2>/dev/null)"
    MISSING=()
    for f in "${FORMULAS[@]}"; do echo "$INSTALLED_FORMULAS" | grep -qx "${f##*/}" || MISSING+=("${f##*/}"); done
    if [ ${#MISSING[@]} -eq 0 ]; then ok "all ${#FORMULAS[@]} installed"; else bad "not installed: ${MISSING[*]}"; fi
    say "Retired tools"
    LEFT=()
    for c in "${OLD_CASKS[@]}"; do echo "$INSTALLED_CASKS" | grep -qx "$c" && LEFT+=("$c"); done
    for f in "${OLD_FORMULAS[@]}"; do echo "$INSTALLED_FORMULAS" | grep -qx "$f" && LEFT+=("$f"); done
    if [ ${#LEFT[@]} -eq 0 ]; then ok "none installed"; else bad "still installed: ${LEFT[*]}"; fi
  fi

  if [ "$CHIP" = intel ]; then
    say "Command-line tools (Intel: from mise and cargo)"
    if command -v mise >/dev/null 2>&1; then
      for t in "${CORE_MISE_TOOLS[@]}"; do
        mise where "$t" >/dev/null 2>&1 && ok "${t##*/}" || bad "${t##*/} is not installed (mise)"
      done
    else
      bad "mise is not installed"
    fi
    for t in "${CORE_CRATES[@]}"; do
      [ -x "$HOME/.cargo/bin/${t##*:}" ] && ok "${t##*:}" || bad "${t##*:} is not installed (cargo)"
    done
  fi

  say "Config files (repo compared with this Mac)"
  if [ ! -e "$HOME/.zshrc" ]; then bad "~/.zshrc is missing"
  elif cmp -s "$REPO/zshrc" "$HOME/.zshrc"; then ok "~/.zshrc"; else bad "~/.zshrc differs from the repo"; fi
  for d in "${CONFIG_DIRS[@]}"; do
    [ -d "$REPO/config/$d" ] || continue
    if [ ! -d "$HOME/.config/$d" ]; then bad "~/.config/$d is missing"; continue; fi
    DIFF="$(diff -rq -x .DS_Store -x Spoons -x '*.before-*' -x automatic_backups -x lazy-lock.json "$REPO/config/$d" "$HOME/.config/$d" 2>&1)"
    if [ -z "$DIFF" ]; then ok "~/.config/$d"; else bad "~/.config/$d differs ($(echo "$DIFF" | wc -l | tr -d ' ') files)"; fi
  done
  for f in "$REPO"/bin/*; do
    [ -f "$f" ] || continue
    n="$(basename "$f")"
    if cmp -s "$f" "$HOME/.local/bin/$n"; then ok "~/.local/bin/$n"; else bad "~/.local/bin/$n is missing or differs"; fi
  done

  say "Settings"
  WRONG=0
  for row in "${SETTINGS[@]}"; do
    IFS='|' read -r domain key type value <<< "${row%%#*}"
    value="${value%"${value##*[![:space:]]}"}"
    want="$value"
    [ "$type" = bool ] && { [ "$value" = true ] && want=1 || want=0; }
    have="$(defaults read "$domain" "$key" 2>/dev/null)"
    if [ "$have" != "$want" ]; then
      WRONG=$((WRONG + 1))
      bad "$domain $key is '${have:-unset}', should be '$want'"
    fi
  done
  [ "$WRONG" -eq 0 ] && ok "all ${#SETTINGS[@]} settings as expected"
  KEYS_OK=1
  for pair in "${DESKTOP_KEYS[@]}"; do
    n=${pair%%:*}
    on="$(/usr/libexec/PlistBuddy -c "Print :AppleSymbolicHotKeys:$((117 + n)):enabled" "$HOTKEYS" 2>/dev/null)"
    mod="$(/usr/libexec/PlistBuddy -c "Print :AppleSymbolicHotKeys:$((117 + n)):value:parameters:2" "$HOTKEYS" 2>/dev/null)"
    [ "$on" = true ] && [ "$mod" = 524288 ] || KEYS_OK=0
  done
  if [ "$KEYS_OK" = 1 ]; then ok "Option+1..9 switch desktops"; else bad "Option+1..9 desktop shortcuts are not all set"; fi
  if [ "$(/usr/libexec/PlistBuddy -c "Print :AppleSymbolicHotKeys:64:value:parameters:2" "$HOTKEYS" 2>/dev/null)" = 1835008 ]; then
    ok "Spotlight shortcut set (used for the clipboard history key)"
  else
    bad "Spotlight shortcut is not set, so Super+Ctrl+V can't open the clipboard history"
  fi
  if ls -ldO "$HOME/.config/hammerspoon/init.lua" 2>/dev/null | grep -q uchg; then
    ok "Hammerspoon config is locked"
  else
    bad "Hammerspoon config is not locked (run: omamac-config lock)"
  fi
  for kb in "${PC_KEYBOARDS[@]}"; do
    if defaults -currentHost read -g "com.apple.keyboard.modifiermapping.$kb-0" 2>/dev/null | grep -q 30064771299; then
      ok "Win/Alt swap saved for keyboard $kb"
    else
      bad "Win/Alt swap is not set for keyboard $kb"
    fi
  done

  say "Running"
  for app in "${RUNNING[@]}"; do
    pgrep -x "$app" >/dev/null 2>&1 && ok "$app" || bad "$app is not running"
  done

  say "Developer toolchains"
  if command -v mise >/dev/null 2>&1; then
    for t in "${MISE_TOOLS[@]}"; do
      mise where "$t" >/dev/null 2>&1 && ok "$t" || bad "$t is not installed (mise)"
    done
    for p in "${NPM_GLOBALS[@]}"; do
      mise exec "$NPM_NODE" -- npm ls -g --depth=0 "$p" >/dev/null 2>&1 && ok "$p" || bad "$p is not installed (npm)"
    done
  else
    bad "mise is not installed"
  fi
  if command -v rustup >/dev/null 2>&1; then
    TOOLCHAINS="$(rustup toolchain list 2>/dev/null)"
    echo "$TOOLCHAINS" | grep -q '(.*default.*)' && ok "Rust default toolchain" || bad "Rust has no default toolchain"
    for t in "${RUST_TOOLCHAINS[@]}"; do
      echo "$TOOLCHAINS" | grep -q "^$t" && ok "Rust $t" || bad "Rust $t toolchain is not installed"
    done
    TARGETS="$(rustup target list --installed 2>/dev/null)"
    for t in "${RUST_TARGETS[@]}"; do
      echo "$TARGETS" | grep -qx "$t" && ok "Rust target $t" || bad "Rust target $t is not installed"
    done
  else
    bad "rustup is not installed"
  fi
  for t in "${CARGO_TOOLS[@]}"; do
    [ -x "$HOME/.cargo/bin/${t##*:}" ] && ok "${t##*:}" || bad "${t##*:} is not installed (cargo)"
  done
  if command -v tfenv >/dev/null 2>&1 && tfenv list 2>/dev/null | grep -qw "$TERRAFORM_VERSION"; then
    ok "Terraform $TERRAFORM_VERSION"
  else
    bad "Terraform $TERRAFORM_VERSION is not installed (tfenv)"
  fi
  for e in "${CURSOR_EXTENSIONS[@]}"; do
    if compgen -G "$HOME/.cursor/extensions/$e-*" >/dev/null; then ok "Cursor extension $e"; else bad "Cursor extension $e is not installed"; fi
  done

  echo
  if [ "$PROBLEMS" -eq 0 ]; then
    echo "Everything matches. Nothing to do."
  else
    echo "$PROBLEMS item(s) differ. Run without --check to set them up."
  fi
  echo "Not checked (macOS doesn't let a script see it): Hammerspoon's Accessibility permission."
  echo "Also not checked: the everyday apps in Brewfile (brew bundle check --file Brewfile)."
  exit 0
fi

# ---------- 1. Homebrew ----------
say "This Mac"
if [ "$CHIP" = intel ]; then
  note "Intel: apps come from Homebrew, command-line tools from mise and cargo"
else
  note "Apple silicon: Homebrew installs everything"
fi
[ ${#SKIPPED[@]} -gt 0 ] && note "left out, Apple silicon only: ${SKIPPED[*]}"

say "Homebrew"
if ! find_brew; then
  [ -x /usr/local/bin/brew ] && note "ignoring the Intel Homebrew in /usr/local"
  if [ "$CHIP" = intel ]; then
    install_brew_intel || echo "Setting up Homebrew by hand did not finish."
  else
    note "Installing Homebrew (it will ask for your password)..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi
fi
find_brew || { echo "Homebrew for $CHIP_NAME is not available in $BREW_HOME. Stopping."; exit 1; }
brew_ready
grep -q 'brew shellenv' "$HOME/.zprofile" 2>/dev/null || echo "eval \"\$($PREFIX/bin/brew shellenv)\"" >> "$HOME/.zprofile"
note "Using Homebrew at $PREFIX"
if [ "$BREW_SHARED" = 1 ]; then
  note "It belongs to the account '$BREW_OWNER', and this account can't change it:"
  note "using what is already installed. Anything missing has to be installed"
  note "from that account (the commands are listed at the end)."
fi
BREW_TODO=()                                         # for the Homebrew owner to run

# ---------- 2. Packages ----------
say "Apps"
for cask in "${CASKS[@]}"; do
  if have_cask "$cask"; then
    note "$cask already installed"
  elif [ "$BREW_SHARED" = 1 ]; then
    fail "app $cask is not installed"; BREW_TODO+=("brew install --cask $cask")
  else
    note "installing $cask"
    brew install --cask "$cask" >/dev/null 2>&1 || brew install --cask --adopt "$cask" >/dev/null 2>&1 || fail "app $cask"
  fi
done

say "Command-line tools"
for formula in "${FORMULAS[@]}"; do
  if have_formula "$formula"; then
    note "$formula already installed"
  elif [ "$BREW_SHARED" = 1 ]; then
    fail "tool $formula is not installed"; BREW_TODO+=("brew install $formula")
  else
    note "installing $formula"
    brew install "$formula" >/dev/null 2>&1 || fail "tool $formula"
  fi
done

# Intel only: the rest of the command-line tools, without Homebrew
if [ ${#CORE_MISE_TOOLS[@]} -gt 0 ]; then
  if ensure_mise; then
    use_github_login
    for t in "${CORE_MISE_TOOLS[@]}"; do
      note "${t##*/}"
      mise use --global "$t" >/dev/null 2>&1 || fail "mise ${t##*/}"
    done
  else
    fail "mise could not be installed, so most command-line tools are missing"
  fi
fi
if [ ${#CORE_CRATES[@]} -gt 0 ]; then
  if ensure_rust; then
    for t in "${CORE_CRATES[@]}"; do cargo_tool "$t"; done
  else
    fail "Rust could not be installed, so these are missing: ${CORE_CRATES[*]}"
  fi
fi
if [ ${#OPTIONAL_FORMULAS[@]} -gt 0 ]; then
  for formula in "${OPTIONAL_FORMULAS[@]}"; do
    have_formula "$formula" && continue
    [ "$BREW_SHARED" = 1 ] && { BREW_TODO+=("brew install $formula"); continue; }
    note "trying $formula (Homebrew may have to compile it, or may not manage)"
    brew install "$formula" >/dev/null 2>&1 || fail "optional tool $formula (no ready-made Intel build)"
  done
fi

# ---------- 3. Config files ----------
say "Config files (anything replaced is kept in $BACKUP)"
restore() {  # source in repo, destination
  local src="$1" dst="$2" shown="~${2#"$HOME"}"
  [ -e "$src" ] || return 0
  if same_config "$src" "$dst"; then               # nothing to replace: no backup needed
    note "$shown already matches"
    return 0
  fi
  local kept=""
  if [ -e "$dst" ]; then
    mkdir -p "$BACKUP"
    kept="$BACKUP/$(basename "$dst")"
    mv "$dst" "$kept" || { fail "could not move $shown out of the way"; return 0; }
  fi
  mkdir -p "$(dirname "$dst")"
  cp -R "$src" "$dst" || { fail "copying $shown"; return 0; }
  # Neovim's plugin versions are not in the repo: keep the ones this Mac had
  [ -n "$kept" ] && [ -f "$kept/lazy-lock.json" ] && [ ! -e "$dst/lazy-lock.json" ] && cp "$kept/lazy-lock.json" "$dst/"
  note "restored $shown"
}
# The Hammerspoon config is kept locked (see bin/omamac-config): unlock it to replace it.
HS_DIR="$HOME/.config/hammerspoon"
[ -d "$HS_DIR" ] && { chflags -R nouchg "$HS_DIR" 2>/dev/null; chmod -R u+w "$HS_DIR" 2>/dev/null; }
restore "$REPO/zshrc"                 "$HOME/.zshrc"
restore "$REPO/config/starship.toml"  "$HOME/.config/starship.toml"
for d in "${CONFIG_DIRS[@]}"; do
  restore "$REPO/config/$d" "$HOME/.config/$d"
done
# Where this repo is, so dotfiles-sync saves back to it wherever it was cloned
mkdir -p "$HOME/.config/omamac" && printf '%s\n' "$REPO" > "$HOME/.config/omamac/repo"
mkdir -p "$HOME/.local/bin"
for f in "$REPO"/bin/*; do
  [ -f "$f" ] || continue
  cp "$f" "$HOME/.local/bin/" && chmod +x "$HOME/.local/bin/$(basename "$f")"
done

# Lock the Hammerspoon config again: read-only, and nothing can replace or add files.
chmod -R a-w "$HS_DIR" && chflags -R uchg "$HS_DIR" && note "locked ~/.config/hammerspoon (omamac-config unlock to edit)"

# A Mac with Homebrew somewhere other than /opt/homebrew (Intel) needs the paths adjusted
if [ "$PREFIX" != "/opt/homebrew" ]; then
  note "adjusting paths for Homebrew at $PREFIX"
  grep -rl '/opt/homebrew' "$HOME/.local/bin" 2>/dev/null | while IFS= read -r file; do
    perl -pi -e "s|/opt/homebrew|$PREFIX|g" "$file"
  done
fi

if [ ! -d "$HOME/.config/nvim" ]; then
  note "no Neovim config in the repo - installing the LazyVim starter"
  git clone -q https://github.com/LazyVim/starter "$HOME/.config/nvim" && rm -rf "$HOME/.config/nvim/.git" || fail "LazyVim starter"
fi

# ---------- Git defaults ----------
say "Git"
setg() { git config --global --get "$1" >/dev/null 2>&1 || git config --global "$1" "$2"; }
if command -v delta >/dev/null 2>&1; then          # never point git at a pager that is not there
  setg core.pager delta
  setg interactive.diffFilter "delta --color-only"
  setg delta.navigate true
  setg delta.line-numbers true
else
  fail "delta is missing, so git keeps its plain diff view"
fi
setg merge.conflictstyle zdiff3
setg init.defaultBranch main

# ---------- 4. Settings ----------
say "Settings"
for row in "${SETTINGS[@]}"; do
  IFS='|' read -r domain key type value <<< "${row%%#*}"
  value="${value%"${value##*[![:space:]]}"}"
  defaults write "$domain" "$key" "-$type" "$value" || fail "setting $domain $key"
done
# Spotlight on Ctrl+Option+Cmd+Space: out of the way, and it is what Super+Ctrl+V
# presses to reach Apple's clipboard history.
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 "<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>1835008</integer></array><key>type</key><string>standard</string></dict></dict>"
# Turn off Cmd+Option+Space (Finder search window)
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 65 "<dict><key>enabled</key><false/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>1572864</integer></array><key>type</key><string>standard</string></dict></dict>"
for pair in "${DESKTOP_KEYS[@]}"; do
  n=${pair%%:*}; key=${pair##*:}
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add $((117 + n)) "<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>$((48 + n))</integer><integer>$key</integer><integer>524288</integer></array><key>type</key><string>standard</string></dict></dict>"
done
for kb in "${PC_KEYBOARDS[@]}"; do      # Option (0x7000000E2/E6) <-> Command (0x7000000E3/E7)
  defaults -currentHost write -g "com.apple.keyboard.modifiermapping.$kb-0" -array \
    '<dict><key>HIDKeyboardModifierMappingSrc</key><integer>30064771298</integer><key>HIDKeyboardModifierMappingDst</key><integer>30064771299</integer></dict>' \
    '<dict><key>HIDKeyboardModifierMappingSrc</key><integer>30064771299</integer><key>HIDKeyboardModifierMappingDst</key><integer>30064771298</integer></dict>' \
    '<dict><key>HIDKeyboardModifierMappingSrc</key><integer>30064771302</integer><key>HIDKeyboardModifierMappingDst</key><integer>30064771303</integer></dict>' \
    '<dict><key>HIDKeyboardModifierMappingSrc</key><integer>30064771303</integer><key>HIDKeyboardModifierMappingDst</key><integer>30064771302</integer></dict>'
done
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true' 2>/dev/null || true
killall Dock SystemUIServer ControlCenter 2>/dev/null || true
note "applied (some take effect after you log out and back in)"

# ---------- 5. Start everything ----------
say "Starting apps"
for app in "${LOGIN_APPS[@]}"; do
  osascript -e "tell application \"System Events\" to if not (exists login item \"$app\") then make login item at end with properties {path:\"/Applications/$app.app\", hidden:true}" >/dev/null 2>&1 || fail "$app login item"
  open -gj -a "$app" 2>/dev/null || fail "open $app"
done
open -a Hammerspoon 2>/dev/null || fail "open Hammerspoon"     # its config turns on start-at-login
[ "$CHIP" = silicon ] && { open -a Raycast 2>/dev/null || fail "open Raycast"; }

# ---------- 6. Everyday apps (skipped with --no-apps) ----------
if [ "$APPS" = 1 ]; then
  say "Everyday apps and tools from Brewfile"
  note "apps already installed by hand are taken over by Homebrew where it can;"
  note "the ones it can't take over are reported as failures and left alone"
  note "App Store apps need you signed in to the App Store"
  BUNDLE="$REPO/Brewfile"
  if [ "$CHIP" = intel ]; then
    # Homebrew can still install the apps and tfenv (plain scripts) on Intel. The
    # other tools come from mise and cargo below.
    BUNDLE="$(mktemp -t omamac-brewfile)"
    grep -E "$INTEL_BREWFILE" "$REPO/Brewfile" > "$BUNDLE"
    note "Intel: only the apps and tfenv come from the Brewfile"
  fi
  if [ "$BREW_SHARED" = 1 ]; then
    note "skipped: Homebrew belongs to '$BREW_OWNER' (see the end for what to run there)"
    BREW_TODO+=("brew bundle --file <a copy of this repo>/Brewfile")
  else
    HOMEBREW_CASK_OPTS="${HOMEBREW_CASK_OPTS:+$HOMEBREW_CASK_OPTS }--adopt" \
      brew bundle --file "$BUNDLE" || fail "some Brewfile items (see above)"
  fi

  # ---------- 7. Developer toolchains ----------
  say "Developer toolchains"
  if ensure_mise; then
    use_github_login
    for t in "${MISE_TOOLS[@]}"; do
      note "$t"
      mise use --global "$t" >/dev/null 2>&1 || fail "mise $t"
    done
    for p in "${NPM_GLOBALS[@]}"; do
      if mise exec "$NPM_NODE" -- npm ls -g --depth=0 "$p" >/dev/null 2>&1; then
        note "$p already installed"
      else
        note "installing $p"
        mise exec "$NPM_NODE" -- npm install -g "$p" >/dev/null 2>&1 || fail "npm $p"
      fi
    done
  else
    fail "mise is missing, so Node, Python and Bun were not installed"
  fi

  if ensure_rust; then
    for t in "${RUST_TOOLCHAINS[@]}"; do
      rustup toolchain list | grep -q "^$t" && continue
      note "installing Rust $t"
      rustup toolchain install "$t" --profile minimal >/dev/null 2>&1 || fail "Rust $t"
    done
    for t in "${RUST_TARGETS[@]}"; do
      rustup target add "$t" >/dev/null 2>&1 || fail "Rust target $t"
    done
    for t in "${CARGO_TOOLS[@]}"; do cargo_tool "$t"; done
  else
    fail "Rust could not be set up"
  fi

  if command -v tfenv >/dev/null 2>&1; then
    if tfenv list 2>/dev/null | grep -qw "$TERRAFORM_VERSION"; then
      note "Terraform $TERRAFORM_VERSION already installed"
    else
      note "installing Terraform $TERRAFORM_VERSION"
      [ -n "${TFENV_CONFIG_DIR-}" ] && mkdir -p "$TFENV_CONFIG_DIR"
      { tfenv install "$TERRAFORM_VERSION" && tfenv use "$TERRAFORM_VERSION"; } >/dev/null 2>&1 || fail "Terraform $TERRAFORM_VERSION"
    fi
  else
    fail "tfenv is missing, so Terraform was not installed"
  fi

  if [ -x "$CURSOR_CLI" ]; then
    for e in "${CURSOR_EXTENSIONS[@]}"; do
      if compgen -G "$HOME/.cursor/extensions/$e-*" >/dev/null; then
        note "Cursor extension $e already installed"
      else
        note "installing Cursor extension $e"
        "$CURSOR_CLI" --install-extension "$e" >/dev/null 2>&1 || fail "Cursor extension $e"
      fi
    done
  else
    fail "Cursor is missing, so its extensions were not installed"
  fi
fi

# ---------- Done ----------
OLD=()
for old in "${OLD_CASKS[@]}"; do have_cask "$old" && OLD+=("$old"); done
for old in "${OLD_FORMULAS[@]}"; do have_formula "$old" && OLD+=("$old"); done

say "Finished"
if [ ${#OLD[@]} -gt 0 ]; then
  echo "Older tools from earlier versions of this setup are still installed: ${OLD[*]}"
  echo "Remove them with: brew uninstall ${OLD[*]}"
  echo
fi
if [ ${#FAILED[@]} -gt 0 ]; then
  echo "These steps had problems:"
  for item in "${FAILED[@]}"; do echo "  - $item"; done
  echo
fi
if [ ${#BREW_TODO[@]} -gt 0 ]; then
  echo "Homebrew on this Mac belongs to the account '$BREW_OWNER'. To install what is"
  echo "missing, sign in to that account and run:"
  for item in "${BREW_TODO[@]}"; do echo "  $item"; done
  echo "(the repo: git clone https://github.com/N0rds3c/dotfiles)"
  echo
fi
if [ "$CHIP" = intel ]; then
  cat <<'TXT'
On this Intel Mac a script can't install these, so they are left to you:
  - Raycast (made for Apple silicon only)
  - Speedtest and Hand Mirror: get them from the App Store
  - docker-buildx

TXT
fi
cat <<'TXT'
A few things macOS only lets you do by hand:

  1. Permissions (System Settings > Privacy & Security):
       Accessibility:     Hammerspoon (the only app that needs it)
     Quit and reopen Hammerspoon after granting access.
  2. Raycast: open it once (Super+Space) and finish its welcome screens. The
     first Super+Ctrl+E asks whether to allow the emoji link: allow it.
     (Apple silicon only. On an Intel Mac those two keys open Spotlight and
     the macOS emoji picker instead.)
  3. Mission Control: add the desktops you want (Super+1..9 switches to them,
     Super+Tab goes to the next one).
  4. Do Not Disturb, with Focus > "Share across devices" turned off.
  5. Log out and back in once.
  6. Proton Authenticator: install it from the App Store (it is an iPhone/iPad
     app, which a script can't install).

Then press Super+Return for a terminal and Super+K for all the keys.
Run this again with --check at any time to see whether anything has drifted.
TXT
