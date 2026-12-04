// Uses the GitHub CLI (gh >= 2.40) as token store: each account signs in once via
// `gh auth login`, after that `gh auth switch` changes the active account.
// Git (HTTPS) gets its credentials from `gh auth git-credential`, so a switch applies
// immediately to pull/push/fetch – in the terminal as well as in the Source Control view.

const vscode = require("vscode");
const { execFile } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const HOST = "github.com";
const SSH_MARKER_KEY = "ghPersona.sshCommandWeSet";

let statusItem;
let ghBinary;
let context;
let accountsCache = [];
let refreshing = null;

// ---------------------------------------------------------------- helpers

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    execFile(
      cmd,
      args,
      { timeout: 30000, maxBuffer: 4 * 1024 * 1024, ...opts },
      (err, stdout, stderr) => {
        resolve({
          code: err ? (typeof err.code === "number" ? err.code : 1) : 0,
          stdout: String(stdout || ""),
          stderr: String(stderr || ""),
          err,
        });
      },
    );
  });
}

function cfg() {
  return vscode.workspace.getConfiguration("ghPersona");
}

function expandHome(p) {
  if (!p) return p;
  return p.startsWith("~") ? path.join(os.homedir(), p.slice(1)) : p;
}

function avatarUri(login, size = 64) {
  return vscode.Uri.parse(
    `https://github.com/${encodeURIComponent(login)}.png?size=${size}`,
  );
}

async function findGh() {
  const configured = cfg().get("ghPath");
  const candidates = [
    configured,
    "gh",
    "/opt/homebrew/bin/gh",
    "/usr/local/bin/gh",
    "/usr/bin/gh",
    "C:\\Program Files\\GitHub CLI\\gh.exe",
    process.env.LOCALAPPDATA &&
      path.join(process.env.LOCALAPPDATA, "Programs", "GitHub CLI", "gh.exe"),
    process.env.USERPROFILE &&
      path.join(process.env.USERPROFILE, "scoop", "shims", "gh.exe"),
  ].filter(Boolean);
  for (const c of candidates) {
    if (c !== "gh" && path.isAbsolute(c) && !fs.existsSync(c)) continue;
    const r = await run(c, ["--version"]);
    if (r.code === 0) return c === "gh" ? await absolutePath(c) : c;
  }
  return null;
}

async function absolutePath(cmd) {
  const r = await run(process.platform === "win32" ? "where" : "which", [cmd]);
  const first = r.stdout
    .split(/\r?\n/)
    .map((l) => l.trim())
    .find(Boolean);
  return r.code === 0 && first ? first : cmd;
}

async function gh(args, opts) {
  return run(ghBinary, args, opts);
}

async function git(args, cwd) {
  return run("git", args, cwd ? { cwd } : {});
}

// ---------------------------------------------------------------- accounts

async function listAccounts() {
  // Prefer JSON (gh >= 2.69), otherwise parse the text output.
  const j = await gh(["auth", "status", "--hostname", HOST, "--json", "hosts"]);
  const raw = (j.stdout || "").trim();
  if (raw.startsWith("{")) {
    try {
      const data = JSON.parse(raw);
      return (data.hosts?.[HOST] || []).map((a) => ({
        login: a.login,
        active: !!a.active,
        ok: a.state === "success",
        protocol: a.gitProtocol || "",
        source: a.tokenSource || "",
      }));
    } catch (_) {
      /* fall through */
    }
  }
  const t = await gh(["auth", "status", "--hostname", HOST]);
  const text = `${t.stdout}\n${t.stderr}`;
  const out = [];
  let cur = null;
  for (const line of text.split(/\r?\n/)) {
    const m = line.match(
      /(✓|X|x|!)\s*(?:Logged in to|Failed to log in to)\s+\S+\s+account\s+(\S+)(?:\s+\(([^)]+)\))?/,
    );
    if (m) {
      cur = {
        login: m[2],
        active: false,
        ok: m[1] === "✓",
        protocol: "",
        source: m[3] || "",
      };
      out.push(cur);
      continue;
    }
    if (!cur) continue;
    const act = line.match(/Active account:\s*(true|false)/);
    if (act) cur.active = act[1] === "true";
    const proto = line.match(/Git operations protocol:\s*(\S+)/);
    if (proto) cur.protocol = proto[1];
  }
  return out;
}

async function refresh() {
  if (refreshing) return refreshing;
  refreshing = (async () => {
    if (!ghBinary) ghBinary = await findGh();
    if (!ghBinary) {
      accountsCache = [];
      statusItem.text = "$(github) gh missing";
      statusItem.tooltip =
        "GitHub CLI (gh) not found – click for install instructions";
      statusItem.command = "ghPersona.switch";
      statusItem.show();
      return;
    }
    accountsCache = await listAccounts();
    const active = accountsCache.find((a) => a.active);
    const md = new vscode.MarkdownString(undefined, true);
    md.supportHtml = true;
    md.isTrusted = true;
    if (active) {
      statusItem.text = `$(github) ${active.login} $(chevron-down)`;
      md.appendMarkdown(
        `<img src="${avatarUri(active.login, 48).toString()}" width="48" height="48"/>\n\n`,
      );
      md.appendMarkdown(`**Active:** ${active.login}\n\n`);
    } else {
      statusItem.text = "$(github) signed out";
      md.appendMarkdown("No GitHub account signed in.\n\n");
    }
    const others = accountsCache.filter((a) => !a.active);
    if (others.length)
      md.appendMarkdown(`Others: ${others.map((a) => a.login).join(", ")}\n\n`);
    md.appendMarkdown("_Click to switch_");
    statusItem.tooltip = md;
    statusItem.command = "ghPersona.switch";
    statusItem.show();
  })().finally(() => {
    refreshing = null;
  });
  return refreshing;
}

// ---------------------------------------------------------------- git side effects

async function workspaceRepos() {
  const roots = new Set();
  for (const f of vscode.workspace.workspaceFolders || []) {
    const r = await git(["rev-parse", "--show-toplevel"], f.uri.fsPath);
    if (r.code === 0 && r.stdout.trim()) roots.add(r.stdout.trim());
  }
  return [...roots];
}

async function resolveIdentity(login) {
  const override = (cfg().get("accounts") || {})[login] || {};
  let name = override.name;
  let email = override.email;
  if (!name || !email) {
    const r = await gh(["api", "user", "--hostname", HOST]);
    if (r.code === 0) {
      try {
        const u = JSON.parse(r.stdout);
        name = name || u.name || u.login;
        email =
          email || u.email || `${u.id}+${u.login}@users.noreply.github.com`;
      } catch (_) {
        /* ignore */
      }
    }
  }
  return { name: name || login, email };
}

async function applyIdentity(login) {
  const scope = cfg().get("gitIdentityScope");
  if (scope === "off") return null;
  const id = await resolveIdentity(login);
  const targets = scope === "workspace" ? await workspaceRepos() : [null];
  for (const repo of targets) {
    const base = repo ? ["config", "--local"] : ["config", "--global"];
    await git([...base, "user.name", id.name], repo || undefined);
    if (id.email)
      await git([...base, "user.email", id.email], repo || undefined);
  }
  return id;
}

async function applySshKey(login) {
  const accounts = cfg().get("accounts") || {};
  const key = expandHome(accounts[login]?.sshKey);
  const current = (
    await git(["config", "--global", "--get", "core.sshCommand"])
  ).stdout.trim();
  const weSet = context.globalState.get(SSH_MARKER_KEY);

  if (key) {
    if (!fs.existsSync(key)) {
      vscode.window.showWarningMessage(
        `SSH key for ${login} not found: ${key}`,
      );
      return;
    }
    if (current && current !== weSet) {
      const pick = await vscode.window.showWarningMessage(
        `core.sshCommand is already set ("${current}"). Overwrite it for ${login}?`,
        "Overwrite",
        "Cancel",
      );
      if (pick !== "Overwrite") return;
    }
    const cmd = `ssh -i "${key.replace(/\\/g, "/")}" -o IdentitiesOnly=yes`;
    await git(["config", "--global", "core.sshCommand", cmd]);
    await context.globalState.update(SSH_MARKER_KEY, cmd);
  } else if (weSet && current === weSet) {
    // Only reset what we set ourselves.
    await git(["config", "--global", "--unset", "core.sshCommand"]);
    await context.globalState.update(SSH_MARKER_KEY, undefined);
  }
}

async function warnAboutSshRemotes(login) {
  const accounts = cfg().get("accounts") || {};
  if (accounts[login]?.sshKey) return;
  for (const repo of await workspaceRepos()) {
    const url = (
      await git(["remote", "get-url", "origin"], repo)
    ).stdout.trim();
    const m = url.match(
      /^(?:git@|ssh:\/\/git@)github\.com[:/](.+?)(?:\.git)?$/,
    );
    if (!m) continue;
    const pick = await vscode.window.showWarningMessage(
      `"${path.basename(repo)}" uses an SSH remote. Switching accounts only affects HTTPS remotes (or configure an sshKey for ${login}).`,
      "Switch remote to HTTPS",
      "Open settings",
      "Ignore",
    );
    if (pick === "Switch remote to HTTPS") {
      await git(
        ["remote", "set-url", "origin", `https://github.com/${m[1]}.git`],
        repo,
      );
      vscode.window.showInformationMessage(
        `origin → https://github.com/${m[1]}.git`,
      );
    } else if (pick === "Open settings") {
      vscode.commands.executeCommand(
        "workbench.action.openSettings",
        "ghPersona.accounts",
      );
    }
  }
}

// ---------------------------------------------------------------- commands

async function ensureGh() {
  if (!ghBinary) ghBinary = await findGh();
  if (ghBinary) return true;
  const pick = await vscode.window.showErrorMessage(
    "The GitHub CLI (gh) is required to store and switch accounts securely.",
    ...(process.platform === "darwin"
      ? ["Install with Homebrew", "Download page"]
      : process.platform === "win32"
        ? ["Install with winget", "Download page"]
        : ["Download page"]),
  );
  if (pick === "Install with Homebrew" || pick === "Install with winget") {
    const term = vscode.window.createTerminal("Install gh");
    term.show();
    term.sendText(
      pick === "Install with winget"
        ? "winget install --id GitHub.cli -e"
        : "brew install gh",
    );
    vscode.window.showInformationMessage(
      "After the installation finishes, restart the IDE so it picks up gh.",
    );
  } else if (pick === "Download page") {
    vscode.env.openExternal(vscode.Uri.parse("https://cli.github.com"));
  }
  return false;
}

async function switchAccount(target) {
  if (!(await ensureGh())) return;
  await refresh();

  let login = typeof target === "string" ? target : undefined;
  if (!login) {
    const items = accountsCache.map((a) => ({
      label: a.login,
      description: a.active
        ? "$(check) active"
        : a.ok
          ? ""
          : "$(warning) Token invalid – sign in again",
      detail: [
        a.protocol && `Protocol: ${a.protocol}`,
        a.source && `Stored in: ${a.source}`,
      ]
        .filter(Boolean)
        .join(" · "),
      iconPath: avatarUri(a.login),
      login: a.login,
    }));
    items.push({ label: "", kind: vscode.QuickPickItemKind.Separator });
    items.push({ label: "$(add) Add account…", action: "add" });
    if (accountsCache.length)
      items.push({ label: "$(sign-out) Sign out account…", action: "remove" });
    items.push({ label: "$(gear) Settings", action: "settings" });

    const pick = await vscode.window.showQuickPick(items, {
      placeHolder: "Select a GitHub account",
      matchOnDetail: true,
    });
    if (!pick) return;
    if (pick.action === "add") return addAccount();
    if (pick.action === "remove") return removeAccount();
    if (pick.action === "settings")
      return vscode.commands.executeCommand(
        "workbench.action.openSettings",
        "ghPersona",
      );
    login = pick.login;
  }

  const acc = accountsCache.find((a) => a.login === login);
  if (!acc)
    return vscode.window.showErrorMessage(`Account ${login} is not signed in.`);
  if (!acc.ok) {
    const p = await vscode.window.showWarningMessage(
      `The token for ${login} is invalid or expired.`,
      "Sign in again",
    );
    if (p) addAccount();
    return;
  }

  await vscode.window
    .withProgress(
      {
        location: vscode.ProgressLocation.Notification,
        title: `Switching to ${login}…`,
      },
      async () => {
        if (!acc.active) {
          const r = await gh([
            "auth",
            "switch",
            "--hostname",
            HOST,
            "--user",
            login,
          ]);
          if (r.code !== 0) throw new Error(r.stderr || r.stdout);
        }
        // Git (HTTPS) uses gh as credential helper -> automatically follows the active account.
        await gh(["auth", "setup-git", "--hostname", HOST]);
        await applySshKey(login);
        const id = await applyIdentity(login);
        await refresh();
        vscode.window.showInformationMessage(
          `GitHub: ${login} is now active${id ? ` · committing as ${id.name} <${id.email}>` : ""}`,
        );
      },
    )
    .then(
      () => warnAboutSshRemotes(login),
      (e) => vscode.window.showErrorMessage(`Switch failed: ${e.message}`),
    );
}

async function addAccount() {
  if (!(await ensureGh())) return;
  // gh is started directly as the terminal process (no shell syntax), so this works the same
  // on macOS, Linux and Windows. The terminal closes when gh exits.
  // Simplest way: browser login with a one-time code (device flow). The code is copied to
  // the clipboard; paste it in the browser and click "Authorize". The extension never sees
  // a password or token; gh stores the token in the system keychain.
  // Works with 2FA and organization SAML SSO.
  const term = vscode.window.createTerminal({
    name: "GitHub Login",
    shellPath: ghBinary,
    shellArgs: [
      "auth",
      "login",
      "--hostname",
      HOST,
      "--web",
      "--clipboard",
      "--git-protocol",
      "https",
      "--skip-ssh-key",
    ],
  });
  term.show();
  vscode.window.showInformationMessage(
    "Sign-in: press Enter in the terminal → browser opens → paste the code (already in your clipboard) → Authorize. " +
      "Tip: make sure you are signed in to github.com with the right account in your browser (or use a private window).",
  );
  const sub = vscode.window.onDidCloseTerminal(async (t) => {
    if (t !== term) return;
    sub.dispose();
    await refresh();
    const active = accountsCache.find((a) => a.active);
    if (active) switchAccount(active.login); // runs gh auth setup-git and applies identity/SSH
  });
  context.subscriptions.push(sub);
}

async function removeAccount() {
  if (!(await ensureGh())) return;
  await refresh();
  const pick = await vscode.window.showQuickPick(
    accountsCache.map((a) => ({
      label: a.login,
      description: a.active ? "active" : "",
      iconPath: avatarUri(a.login),
    })),
    { placeHolder: "Which account do you want to sign out?" },
  );
  if (!pick) return;
  const ok = await vscode.window.showWarningMessage(
    `Sign out ${pick.label}? The stored token will be removed.`,
    { modal: true },
    "Sign out",
  );
  if (ok !== "Sign out") return;
  const r = await gh([
    "auth",
    "logout",
    "--hostname",
    HOST,
    "--user",
    pick.label,
  ]);
  if (r.code !== 0) vscode.window.showErrorMessage(r.stderr || r.stdout);
  await refresh();
}

// ---------------------------------------------------------------- lifecycle

function activate(ctx) {
  context = ctx;
  statusItem = vscode.window.createStatusBarItem(
    "ghPersona.status",
    vscode.StatusBarAlignment.Right,
    1000,
  );
  statusItem.name = "GitHub Account";
  ctx.subscriptions.push(
    statusItem,
    vscode.commands.registerCommand("ghPersona.switch", switchAccount),
    vscode.commands.registerCommand("ghPersona.add", addAccount),
    vscode.commands.registerCommand("ghPersona.remove", removeAccount),
    vscode.commands.registerCommand("ghPersona.refresh", refresh),
    // If the account was switched in a terminal via `gh auth switch`: refresh on focus.
    vscode.window.onDidChangeWindowState((s) => {
      if (s.focused) refresh();
    }),
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (e.affectsConfiguration("ghPersona.ghPath")) {
        ghBinary = undefined;
        refresh();
      }
    }),
  );
  refresh();
}

function deactivate() {}

module.exports = { activate, deactivate };
