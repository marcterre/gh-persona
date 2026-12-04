#!/usr/bin/env bash
# GH Persona – one-step installer for VS Code and Cursor (macOS)
#
#   ./install.sh             build and install into every IDE found
#   ./install.sh update      git pull, then build and install
#   ./install.sh uninstall   remove the extension from every IDE found
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT_ID="local.gh-persona"
DIST_DIR="$SCRIPT_DIR/dist"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[33m!\033[0m %s\n' "$*"; }
fail() { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# confirm "question" [default y|n] – falls back to the default when not interactive
confirm() {
  local default="${2:-y}" hint="[Y/n]" answer
  [[ "$default" == "n" ]] && hint="[y/N]"
  if [[ ! -t 0 ]]; then [[ "$default" == "y" ]]; return; fi
  read -r -p "$1 $hint " answer
  answer="${answer:-$default}"
  [[ "$answer" =~ ^[Yy] ]]
}

# ------------------------------------------------------------------ IDE detection
# Uses each app's own CLI by full path: on some Macs `code` actually belongs to Cursor.
find_cli() {
  local app="$1" bin="$2" dir
  for dir in "/Applications" "$HOME/Applications"; do
    if [[ -x "$dir/$app/Contents/Resources/app/bin/$bin" ]]; then
      printf '%s\n' "$dir/$app/Contents/Resources/app/bin/$bin"
      return 0
    fi
  done
  return 1
}

IDE_NAMES=()
IDE_CLIS=()
detect_ides() {
  local cli
  if cli="$(find_cli "Visual Studio Code.app" code)"; then IDE_NAMES+=("VS Code"); IDE_CLIS+=("$cli"); fi
  if cli="$(find_cli "Cursor.app" cursor)"; then IDE_NAMES+=("Cursor"); IDE_CLIS+=("$cli"); fi
  [[ ${#IDE_CLIS[@]} -gt 0 ]] || fail "Neither VS Code nor Cursor found in /Applications or ~/Applications."
}

ide_list() { local IFS=","; local s="${IDE_NAMES[*]}"; printf '%s\n' "${s//,/, }"; }

# choose_ides "Install into" – lets the user pick which of the found IDEs to use.
# Only one IDE found, or not interactive: uses all found IDEs without asking.
choose_ides() {
  local verb="$1" count=${#IDE_NAMES[@]} i choice
  if [[ $count -eq 1 || ! -t 0 ]]; then
    ok "$verb: $(ide_list)"
    return
  fi
  local all=$((count + 1)) all_label="All"
  [[ $count -eq 2 ]] && all_label="Both"
  echo
  bold "$verb:"
  for i in "${!IDE_NAMES[@]}"; do echo "  $((i + 1))) ${IDE_NAMES[$i]}"; done
  echo "  $all) $all_label"
  while true; do
    read -r -p "Choose 1-$all [$all]: " choice
    choice="${choice:-$all}"
    [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= all )) && break
    warn "Please enter a number between 1 and $all."
  done
  if (( choice != all )); then
    IDE_NAMES=("${IDE_NAMES[$((choice - 1))]}")
    IDE_CLIS=("${IDE_CLIS[$((choice - 1))]}")
  fi
  ok "$verb: $(ide_list)"
  echo
}

# ------------------------------------------------------------------ prerequisites
ensure_tool() {
  local cmd="$1" formula="$2" why="$3"
  if command -v "$cmd" >/dev/null 2>&1; then ok "$cmd found ($(command -v "$cmd"))"; return; fi
  warn "$cmd is missing – $why"
  command -v brew >/dev/null 2>&1 || fail "Homebrew not found. Install $cmd manually and run this script again."
  confirm "Install $formula with Homebrew now?" y || fail "$cmd is required."
  brew install "$formula"
  ok "$cmd installed"
}

# ------------------------------------------------------------------ steps
build() {
  bold "Building extension…"
  local version
  version="$(node -p "require('$SCRIPT_DIR/package.json').version")"
  VSIX="$DIST_DIR/gh-persona-$version.vsix"
  mkdir -p "$DIST_DIR"
  (cd "$SCRIPT_DIR" && npx --yes @vscode/vsce package --allow-missing-repository --out "$VSIX" >/dev/null)
  ok "Built $(basename "$VSIX")"
}

install_into_ides() {
  bold "Installing…"
  local i
  for i in "${!IDE_CLIS[@]}"; do
    if "${IDE_CLIS[$i]}" --install-extension "$VSIX" --force >/dev/null 2>&1; then
      ok "Installed in ${IDE_NAMES[$i]}"
    else
      warn "Installation in ${IDE_NAMES[$i]} failed – try: \"${IDE_CLIS[$i]}\" --install-extension \"$VSIX\" --force"
    fi
  done
}

setup_accounts() {
  bold "GitHub accounts…"
  if gh auth status --hostname github.com >/dev/null 2>&1; then
    ok "Signed in: $(gh auth status --hostname github.com 2>&1 | sed -n 's/.*account \([^ ]*\).*/\1/p' | paste -sd, - | sed 's/,/, /g')"
    confirm "Add another GitHub account now?" n && login_account
  else
    warn "No GitHub account signed in yet."
    confirm "Sign in now?" y && login_account
  fi
  # Let Git (HTTPS) use the active gh account.
  gh auth setup-git --hostname github.com >/dev/null 2>&1 && ok "Git uses the active gh account for HTTPS remotes"
}

login_account() {
  echo
  echo "  Press Enter → the browser opens → paste the one-time code (already in your clipboard) → Authorize."
  echo "  Tip: sign in to github.com with the account you want to add (or use a private window)."
  echo
  gh auth login --hostname github.com --web --clipboard --git-protocol https --skip-ssh-key
  confirm "Add another GitHub account?" n && login_account || true
}

uninstall() {
  bold "Uninstalling…"
  local i
  for i in "${!IDE_CLIS[@]}"; do
    if "${IDE_CLIS[$i]}" --uninstall-extension "$EXT_ID" >/dev/null 2>&1; then
      ok "Removed from ${IDE_NAMES[$i]}"
    else
      warn "Not installed in ${IDE_NAMES[$i]}"
    fi
  done
  echo
  echo "Your gh accounts were left untouched. Remove one with: gh auth logout --hostname github.com --user <login>"
}

finish() {
  echo
  bold "Done."
  echo "Reload each open window: Cmd+Shift+P → \"Developer: Reload Window\"."
  echo "Then click \"GitHub <login> ⌄\" in the status bar to switch accounts."
}

# ------------------------------------------------------------------ main
case "${1:-install}" in
  install)
    detect_ides
    choose_ides "Install into"
    ensure_tool gh gh "needed to store and switch accounts"
    ensure_tool node node "needed to build the extension"
    build
    install_into_ides
    setup_accounts
    finish
    ;;
  update)
    detect_ides
    choose_ides "Update in"
    bold "Updating source…"
    git -C "$SCRIPT_DIR" pull --ff-only
    ensure_tool node node "needed to build the extension"
    build
    install_into_ides
    finish
    ;;
  uninstall)
    detect_ides
    choose_ides "Remove from"
    uninstall
    ;;
  -h|--help|help)
    sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    fail "Unknown command: $1 (use install, update or uninstall)"
    ;;
esac
