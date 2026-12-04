# GH Persona - one-step installer for VS Code and Cursor (Windows)
#
#   powershell -ExecutionPolicy Bypass -File install.ps1             build and install into every IDE found
#   powershell -ExecutionPolicy Bypass -File install.ps1 update      git pull, then build and install
#   powershell -ExecutionPolicy Bypass -File install.ps1 uninstall   remove the extension from every IDE found
#
# Works with Windows PowerShell 5.1 and PowerShell 7. ASCII only on purpose (PS 5.1 reads
# files without BOM as ANSI).

param([string]$Command = 'install')

# 'Continue' on purpose: with 'Stop', Windows PowerShell 5.1 aborts as soon as a native
# command (gh, npx, code) writes to stderr. Errors are checked via $LASTEXITCODE instead.
$ErrorActionPreference = 'Continue'
$ScriptDir = Split-Path -Parent $PSCommandPath
$ExtId = 'local.gh-persona'
$DistDir = Join-Path $ScriptDir 'dist'

function Write-Step($msg) { Write-Host $msg -ForegroundColor White }
function Write-Ok($msg)   { Write-Host "[ok] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "[!]  $msg" -ForegroundColor Yellow }
function Fail($msg)       { Write-Host "[x]  $msg" -ForegroundColor Red; exit 1 }

function Confirm-Choice([string]$Question, [string]$Default = 'y') {
  $hint = if ($Default -eq 'y') { '[Y/n]' } else { '[y/N]' }
  if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) { return ($Default -eq 'y') }
  $answer = Read-Host "$Question $hint"
  if ([string]::IsNullOrWhiteSpace($answer)) { $answer = $Default }
  return ($answer -match '^[Yy]')
}

function Update-SessionPath {
  # winget installs update PATH for new shells only - reload it for this session.
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# ------------------------------------------------------------------ IDE detection
# Uses each app's own CLI by full path, so the extension always lands in the right IDE.
function Find-Ides {
  $candidates = @(
    @{ Name = 'VS Code'; Paths = @(
        "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd",
        "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd") },
    @{ Name = 'Cursor'; Paths = @(
        "$env:LOCALAPPDATA\Programs\cursor\resources\app\bin\cursor.cmd",
        "$env:ProgramFiles\cursor\resources\app\bin\cursor.cmd") }
  )
  $found = @()
  foreach ($c in $candidates) {
    $cli = $c.Paths | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($cli) { $found += [pscustomobject]@{ Name = $c.Name; Cli = $cli } }
  }
  if ($found.Count -eq 0) { Fail 'Neither VS Code nor Cursor found (looked in %LOCALAPPDATA%\Programs and %ProgramFiles%).' }
  return $found
}

# Lets the user pick which of the found IDEs to use.
# Only one IDE found, or not interactive: uses all found IDEs without asking.
function Select-Ides($Ides, [string]$Verb) {
  $Ides = @($Ides)
  $count = $Ides.Count
  if ($count -eq 1 -or -not [Environment]::UserInteractive -or [Console]::IsInputRedirected) {
    Write-Ok "$($Verb): $(($Ides | ForEach-Object { $_.Name }) -join ', ')"
    return $Ides
  }
  $all = $count + 1
  $allLabel = if ($count -eq 2) { 'Both' } else { 'All' }
  Write-Host ''
  Write-Step "$($Verb):"
  for ($i = 0; $i -lt $count; $i++) { Write-Host "  $($i + 1)) $($Ides[$i].Name)" }
  Write-Host "  $all) $allLabel"
  while ($true) {
    $choice = Read-Host "Choose 1-$all [$all]"
    if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "$all" }
    $n = 0
    if ([int]::TryParse($choice, [ref]$n) -and $n -ge 1 -and $n -le $all) { break }
    Write-Warn "Please enter a number between 1 and $all."
  }
  if ($n -ne $all) { $Ides = @($Ides[$n - 1]) }
  Write-Ok "$($Verb): $(($Ides | ForEach-Object { $_.Name }) -join ', ')"
  Write-Host ''
  return $Ides
}

# ------------------------------------------------------------------ prerequisites
function Ensure-Tool([string]$Cmd, [string]$WingetId, [string]$Why) {
  $existing = Get-Command $Cmd -ErrorAction SilentlyContinue
  if ($existing) { Write-Ok "$Cmd found ($($existing.Source))"; return }
  Write-Warn "$Cmd is missing - $Why"
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Fail "winget not found. Install $Cmd manually and run this script again." }
  if (-not (Confirm-Choice "Install $WingetId with winget now?" 'y')) { Fail "$Cmd is required." }
  winget install --id $WingetId -e --accept-source-agreements --accept-package-agreements
  Update-SessionPath
  if (-not (Get-Command $Cmd -ErrorAction SilentlyContinue)) { Fail "$Cmd was installed but is not on PATH yet. Open a new terminal and run this script again." }
  Write-Ok "$Cmd installed"
}

# ------------------------------------------------------------------ steps
function Build-Extension {
  Write-Step 'Building extension...'
  $version = node -p "require(process.argv[1]).version" (Join-Path $ScriptDir 'package.json')
  $script:Vsix = Join-Path $DistDir "gh-persona-$version.vsix"
  New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
  Push-Location $ScriptDir
  try {
    npx --yes @vscode/vsce package --allow-missing-repository --out $script:Vsix | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'Build failed.' }
  } finally { Pop-Location }
  Write-Ok "Built $(Split-Path -Leaf $script:Vsix)"
}

function Install-IntoIdes($Ides) {
  Write-Step 'Installing...'
  foreach ($ide in $Ides) {
    & $ide.Cli --install-extension $script:Vsix --force *> $null
    if ($LASTEXITCODE -eq 0) { Write-Ok "Installed in $($ide.Name)" }
    else { Write-Warn "Installation in $($ide.Name) failed - try: & '$($ide.Cli)' --install-extension '$script:Vsix' --force" }
  }
}

function Login-Account {
  Write-Host ''
  Write-Host '  Press Enter -> the browser opens -> paste the one-time code (already in your clipboard) -> Authorize.'
  Write-Host '  Tip: sign in to github.com with the account you want to add (or use a private window).'
  Write-Host ''
  gh auth login --hostname github.com --web --clipboard --git-protocol https --skip-ssh-key
  if (Confirm-Choice 'Add another GitHub account?' 'n') { Login-Account }
}

function Setup-Accounts {
  Write-Step 'GitHub accounts...'
  $status = (gh auth status --hostname github.com 2>&1) | Out-String
  if ($LASTEXITCODE -eq 0) {
    $logins = [regex]::Matches($status, 'account (\S+)') | ForEach-Object { $_.Groups[1].Value }
    Write-Ok "Signed in: $($logins -join ', ')"
    if (Confirm-Choice 'Add another GitHub account now?' 'n') { Login-Account }
  } else {
    Write-Warn 'No GitHub account signed in yet.'
    if (Confirm-Choice 'Sign in now?' 'y') { Login-Account }
  }
  # Let Git (HTTPS) use the active gh account.
  gh auth setup-git --hostname github.com *> $null
  if ($LASTEXITCODE -eq 0) { Write-Ok 'Git uses the active gh account for HTTPS remotes' }
}

function Uninstall-FromIdes($Ides) {
  Write-Step 'Uninstalling...'
  foreach ($ide in $Ides) {
    & $ide.Cli --uninstall-extension $ExtId *> $null
    if ($LASTEXITCODE -eq 0) { Write-Ok "Removed from $($ide.Name)" } else { Write-Warn "Not installed in $($ide.Name)" }
  }
  Write-Host ''
  Write-Host 'Your gh accounts were left untouched. Remove one with: gh auth logout --hostname github.com --user <login>'
}

function Show-Finish {
  Write-Host ''
  Write-Step 'Done.'
  Write-Host 'Reload each open window: Ctrl+Shift+P -> "Developer: Reload Window".'
  Write-Host 'Then click "GitHub <login>" in the status bar to switch accounts.'
}

# ------------------------------------------------------------------ main
switch ($Command.ToLower()) {
  'install' {
    $ides = Select-Ides (Find-Ides) 'Install into'
    Ensure-Tool 'gh' 'GitHub.cli' 'needed to store and switch accounts'
    Ensure-Tool 'node' 'OpenJS.NodeJS.LTS' 'needed to build the extension'
    Build-Extension
    Install-IntoIdes $ides
    Setup-Accounts
    Show-Finish
  }
  'update' {
    $ides = Select-Ides (Find-Ides) 'Update in'
    Write-Step 'Updating source...'
    git -C $ScriptDir pull --ff-only
    if ($LASTEXITCODE -ne 0) { Fail 'git pull failed.' }
    Ensure-Tool 'node' 'OpenJS.NodeJS.LTS' 'needed to build the extension'
    Build-Extension
    Install-IntoIdes $ides
    Show-Finish
  }
  'uninstall' {
    Uninstall-FromIdes (Select-Ides (Find-Ides) 'Remove from')
  }
  { $_ -in 'help', '-h', '--help' } {
    Get-Content $PSCommandPath -TotalCount 6 | ForEach-Object { $_ -replace '^# ?', '' }
  }
  default { Fail "Unknown command: $Command (use install, update or uninstall)" }
}
