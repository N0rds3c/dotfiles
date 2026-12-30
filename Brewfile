# Everyday apps and command-line tools that are not part of the Omamac setup
# itself (install.sh installs those first, then everything here). To skip
# this list run install.sh with --no-apps; to install only this list:
#
#   brew bundle --file ~/dotfiles/Brewfile
#
# The developer toolchains (Node, Python, Bun, Rust, Terraform, Claude Code,
# Cursor extensions) are installed by install.sh after this list.
#
# Proton Authenticator is an iPhone/iPad app from the Mac App Store, which
# can't be installed from a script: install it by hand.

tap "getsentry/tools"

# Apps
cask "cursor"
cask "google-chrome"
cask "brave-browser"
cask "slack"
cask "spotify"
cask "proton-mail"
cask "proton-pass"
cask "proton-drive"
cask "github"            # GitHub Desktop
cask "basecamp"
cask "claude"
cask "grok-bot"

# Mac App Store apps (sign in to the App Store first)
brew "mas"
mas "Speedtest", id: 1153157709
mas "Hand Mirror", id: 1502839586

# Command-line tools
brew "awscli"
brew "colima"
brew "docker"
brew "docker-buildx"
brew "rustup"            # Rust itself comes from rustup (see install.sh)
brew "cargo-deny"
brew "tfenv"
brew "gitleaks"
brew "getsentry/tools/sentry-cli"
