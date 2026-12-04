# GH Persona

Switch between multiple GitHub accounts with one click – in VS Code and Cursor.

The status bar (bottom right) shows `GitHub <login> ⌄`. Click it to open the account picker (with avatars), where you can also *add* and *sign out* accounts. Hover over it to see the active account's avatar.

> The status bar can only render text and icons, not images – that's why it shows the GitHub logo instead of your profile picture.

## What happens when you switch

1. `gh auth switch` sets the active account (tokens are stored securely in the system keychain).
2. `gh auth setup-git` makes Git use the active account's token for **HTTPS** remotes, so pull/push/fetch immediately run as the selected account.
3. `user.name` / `user.email` are set (profile name and GitHub noreply address by default, can be overridden).
4. Optional: for **SSH** remotes, `core.sshCommand` is pointed at the account's SSH key.

Access rights are enforced by GitHub itself: if the active account has no access to a repository, pull/push is rejected. The extension only chooses which account signs in.

## Installation

Works with VS Code and/or Cursor on **macOS** and **Windows**. One command does everything.

### macOS

```bash
git clone https://github.com/marcterre/gh-persona.git ~/gh-persona && ~/gh-persona/install.sh
```

| | |
|---|---|
| Update | `~/gh-persona/install.sh update` |
| Uninstall | `~/gh-persona/install.sh uninstall` |

Afterwards reload each open window: `Cmd+Shift+P` → **Developer: Reload Window**.

### Windows

Run in **PowerShell** (no admin rights needed). If Git is not installed yet, install it first with `winget install --id Git.Git -e` and open a new PowerShell window.

```powershell
git clone https://github.com/marcterre/gh-persona.git "$HOME\gh-persona"; powershell -ExecutionPolicy Bypass -File "$HOME\gh-persona\install.ps1"
```

| | |
|---|---|
| Update | `powershell -ExecutionPolicy Bypass -File "$HOME\gh-persona\install.ps1" update` |
| Uninstall | `powershell -ExecutionPolicy Bypass -File "$HOME\gh-persona\install.ps1" uninstall` |

`-ExecutionPolicy Bypass` only applies to this one call – it does not change your system's script policy.

Afterwards reload each open window: `Ctrl+Shift+P` → **Developer: Reload Window**.

### What the installer does

1. asks where to install the extension – if both IDEs are found:

   ```
   Install into:
     1) VS Code
     2) Cursor
     3) Both
   Choose 1-3 [3]:
   ```

   (`update` and `uninstall` ask the same way; with only one IDE installed there is no question),
2. checks for the GitHub CLI (`gh`) and Node.js and offers to install them (Homebrew on macOS, winget on Windows),
3. builds the extension,
4. installs it into the chosen IDE(s) – using each app's own CLI by full path, because on some machines `code` actually belongs to Cursor,
5. offers to sign in your GitHub accounts (browser login with a one-time code, the script never sees a password or token),
6. makes Git use the active account for HTTPS remotes.

**Add another account** later: click the status bar entry → *Add account…*, or run the installer again.

<details>
<summary>Manual installation on macOS (individual commands)</summary>

All commands are for macOS with `zsh`/`bash`. Copy them one block at a time.

#### 1. Prerequisites

GitHub CLI (stores the tokens and does the actual switching):

```bash
brew install gh
```

Node.js (only needed to build the `.vsix` package):

```bash
brew install node
```

Check that both are available:

```bash
gh --version && node --version
```

#### 2. Get the source

```bash
git clone https://github.com/marcterre/gh-persona.git ~/gh-persona
```

```bash
cd ~/gh-persona
```

#### 3. Build the extension

```bash
npx --yes @vscode/vsce package --allow-missing-repository
```

This creates `gh-persona-<version>.vsix` in the project folder.

#### 4. Install

> **Note:** On some Macs the `code` command actually belongs to Cursor (check with `ls -l "$(which code)"`). The commands below use the full path of each app's own CLI, so they always install into the right IDE.

**VS Code:**

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" --install-extension "$(ls -t ~/gh-persona/gh-persona-*.vsix | head -1)" --force
```

**Cursor:**

```bash
"/Applications/Cursor.app/Contents/Resources/app/bin/cursor" --install-extension "$(ls -t ~/gh-persona/gh-persona-*.vsix | head -1)" --force
```

Then reload each open window: `Cmd+Shift+P` → **Developer: Reload Window**.

Check that it is installed:

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" --list-extensions --show-versions | grep gh-persona
```

```bash
"/Applications/Cursor.app/Contents/Resources/app/bin/cursor" --list-extensions --show-versions | grep gh-persona
```

#### 5. Add your accounts (once per account)

Click the status bar entry → **Add account…**, or run it directly in a terminal:

```bash
gh auth login --hostname github.com --web --clipboard --git-protocol https --skip-ssh-key
```

Press Enter → the browser opens → paste the one-time code (already in your clipboard) → *Authorize*.
Before adding the second account, sign out of github.com in your browser (or use a private window), otherwise the account you are currently signed in with gets linked again.

Make Git use the active `gh` account for HTTPS remotes:

```bash
gh auth setup-git --hostname github.com
```

Show all signed-in accounts and which one is active:

```bash
gh auth status
```

From then on, switch via the status bar entry. The terminal equivalent is:

```bash
gh auth switch --hostname github.com --user <login>
```

#### Update to a new version

```bash
cd ~/gh-persona && git pull && npx --yes @vscode/vsce package --allow-missing-repository
```

Then run the two install commands from step 4 again (`--force` overwrites the old version) and reload the windows.

#### Uninstall

```bash
"/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" --uninstall-extension local.gh-persona
```

```bash
"/Applications/Cursor.app/Contents/Resources/app/bin/cursor" --uninstall-extension local.gh-persona
```

Optionally remove a stored account from `gh` as well:

```bash
gh auth logout --hostname github.com --user <login>
```

#### Troubleshooting

- `ENOENT: no such file or directory … .vsix` – the path to the `.vsix` is wrong. Use the commands above (they use the absolute path) or `cd ~/gh-persona` first.
- Status bar shows `gh missing` – install the GitHub CLI (step 1) or set `ghPersona.ghPath` to the full path of `gh` (`which gh`).
- Push is rejected after switching – check the remote with `git remote -v`. SSH remotes (`git@github.com:…`) ignore the switch; change it to HTTPS:

  ```bash
  git remote set-url origin https://github.com/<owner>/<repo>.git
  ```

</details>

## Settings

```jsonc
"ghPersona.accounts": {
  "personal-login": { "email": "me@personal.com" },
  "work-login":     { "email": "me@company.com", "sshKey": "~/.ssh/id_ed25519_work" }
},
"ghPersona.gitIdentityScope": "global" // or "workspace" / "off"
```

## Notes

- Repositories with an SSH remote (`git@github.com:…`) are not affected by the token switch. Either configure an `sshKey` per account or switch the remote to HTTPS (the extension offers to do this).
- A switch made in the terminal via `gh auth switch` is picked up the next time the window gets focus.
