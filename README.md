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

## Setup

1. Install the GitHub CLI: `brew install gh` (if not installed yet).
2. Install the extension: `code --install-extension gh-persona-0.3.0.vsix`
   (Cursor: `cursor --install-extension …`, or in the Extensions view `…` → *Install from VSIX…*).
3. Click the status bar entry → **Add account…** – once per account.
   In the terminal: press Enter → the browser opens → paste the one-time code (already in your clipboard) → *Authorize*.
   The extension never sees a password or token. Tip: sign in to github.com with the right account in your browser first (or use a private window).
4. From then on: click the status bar entry → pick an account.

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

## Build

```bash
npx @vscode/vsce package --allow-missing-repository
```
