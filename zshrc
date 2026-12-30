# Omamac scripts (dotfiles-sync, omamac-config)
export PATH="$HOME/.local/bin:$PATH"
# Rust: Homebrew's rustup keeps cargo and rustc off the PATH, and the tools cargo
# installs (cargo-fuzz, wasm-pack) live in ~/.cargo/bin
[ -d "${HOMEBREW_PREFIX:-/opt/homebrew}/opt/rustup/bin" ] && PATH="${HOMEBREW_PREFIX:-/opt/homebrew}/opt/rustup/bin:$PATH"
[ -d "$HOME/.cargo/bin" ] && PATH="$HOME/.cargo/bin:$PATH"
# Each tool only if it is installed, so a missing one doesn't print an error in every new shell
command -v starship >/dev/null 2>&1 && eval "$(starship init zsh)"
command -v zoxide   >/dev/null 2>&1 && eval "$(zoxide init zsh)"
command -v mise     >/dev/null 2>&1 && eval "$(mise activate zsh)"
# Terraform versions in this account's own folder, when install.sh set one up
# (it does where Homebrew belongs to another macOS account)
[ -d "$HOME/.config/tfenv" ] && export TFENV_CONFIG_DIR="$HOME/.config/tfenv"
command -v eza      >/dev/null 2>&1 && alias ls='eza -lh --group-directories-first --icons=auto'
alias lg='lazygit'

# >>> omamac dev shell >>>
if command -v fzf >/dev/null 2>&1; then source <(fzf --zsh); fi
alias t='tmux new-session -A -s main'
_omp="${HOMEBREW_PREFIX:-/opt/homebrew}"
[ -f "$_omp/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ] && source "$_omp/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
# syntax highlighting must be loaded last
[ -f "$_omp/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ] && source "$_omp/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
unset _omp
# <<< omamac dev shell <<<
