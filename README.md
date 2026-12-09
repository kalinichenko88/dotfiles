# dotfiles

Reproducible macOS workstation setup for Apple Silicon: Homebrew packages,
pinned runtimes, and the configuration for Git, Zsh, Neovim, WezTerm, agterm,
GitHub CLI, Starship, Docker, and Claude Code.

Every command is idempotent and refuses to overwrite a file it does not manage.
Only `make cleanup` ever uninstalls anything, and only when asked.

## Install on a new Mac

**1. Prerequisites and clone**

```bash
curl -fsSL https://raw.githubusercontent.com/kalinichenko88/dotfiles/main/scripts/preinstall.sh | bash
```

That installs Apple's Command Line Tools, which provide `git`, and clones this
repository to `~/Dev/Personal/dotfiles`. Rerunning it is harmless.

The clone uses **HTTPS on purpose**: the SSH key lives in 1Password, which the
bootstrap installs from the `Brewfile` inside this repository, so requiring SSH
here would be a loop with no way in. Switching the remote to SSH is the last
step, after 1Password is signed in.

By hand, if you prefer:

```bash
xcode-select --install          # skip if already present
git clone https://github.com/kalinichenko88/dotfiles.git ~/Dev/Personal/dotfiles
cd ~/Dev/Personal/dotfiles
```

**2. Preview, then apply**

```bash
DRY_RUN=1 INSTALL_HOMEBREW=1 make bootstrap    # prints every command, changes nothing
INSTALL_HOMEBREW=1 make bootstrap
```

`INSTALL_HOMEBREW=1` is only needed when Homebrew is absent; installing it is
never inferred from a plain bootstrap request. Bootstrap runs in this order:

1. platform check — Apple Silicon macOS with Command Line Tools;
2. Homebrew, then `Brewfile` and `Brewfile.local` if present;
3. pinned NVM and the exact Node version;
4. the `~/Dev` project directories, then all configuration — `sudo` asks for
   your password once, to install the socket-buffer LaunchDaemon WezTerm needs;
5. strict `doctor` verification;
6. `~/.config/dotfiles/bootstrap-complete` — written only after 1-5 pass.

Every tap a Brewfile declares is trusted first. Homebrew refuses to load a
formula or cask from an untrusted third-party tap, and `brew bundle` stops at
the first one, so declaring a tap here is what authorizes it — no separate
`brew trust` run.

A step that fails does not abandon the ones after it. Bootstrap names the
failure, keeps going, then lists everything that needs attention and exits
non-zero, so one stubborn cask cannot leave the shell and editor unconfigured.

Software already installed by hand usually does not stop the run either:
`brew bundle install` adopts an existing `/Applications/Name.app`. Note that it
adopts even when the installed version differs from the cask's, and records the
cask's version — so an adopted app that is behind looks current to
`brew upgrade`. `brew reinstall --cask <token>` fixes that one. Adoption does
fail when the existing bundle's files cannot be re-permissioned (`chmod ...
Operation not permitted`); move that app to the Trash and rerun, or keep the
copy you have and let `doctor` report the cask as missing.

**3. Resolve conflicts, if any are reported**

If an unmanaged file already sits at a target path, that unit fails and names
it. Inspect it, then rerun with backups enabled:

```bash
FORCE=1 make config-install     # moves each conflict to <name>.backup.<timestamp>
FORCE=1 make config-ssh         # or just the unit that was named
```

The merged files — Docker config, agterm settings and Claude settings — take no
`FORCE`. When one of them is a directory or a broken link, move it away by hand
and rerun.

**4. Install what Homebrew cannot**

The run prints the checklist from `setup/manual-checks.tsv` — the CLIs that ship
with their own installers. Install those, then log in using
[`setup/manual-apps.md`](setup/manual-apps.md).

**5. Verify**

```bash
make doctor
```

On first Neovim launch, install the parsers listed in
[`nvim/README.md`](nvim/README.md).

**6. Switch the remote to SSH**

Once 1Password is signed in and its SSH agent is on, this machine can push:

```bash
git remote set-url origin git@github.com:kalinichenko88/dotfiles.git
```

## Update an existing Mac

```bash
make update
```

`make update` fast-forwards this checkout, refreshes Homebrew, reapplies both
Brewfiles, the pinned Node manifest and every configuration unit, upgrades
packages, and finishes with a `doctor` pass. A step that fails is recorded and
the run continues, the same way bootstrap behaves: an offline `brew update` must
not cost this machine the configuration it was about to apply. It applies everything that pass then verifies, so a pull that
bumps any manifest needs no second command. Casks that update themselves are left alone — Homebrew skips them by
design, and this repository does not use `--greedy`.

WezTerm keeps its panes in a background mux server: Cmd+Q detaches, and the next
launch brings back every window, split and running process (a reboot does not).
`wezterm@nightly` is one of the casks `make update` skips. After reinstalling it
by hand, run `pkill -f wezterm-mux-server` — closing every session — if the new
build fails to connect to the server the old one started.

With many panes, a window can attach to the server and show every tab empty:
macOS sockets buffer only 8 KB, and the window and the server block each other.
`make config-wezterm` installs a LaunchDaemon that raises the buffer at every
boot, through `sudo`; afterwards, quit and reopen only the window.

agterm runs in Live sessions mode (`restoreMode` in `agterm/settings.json`).
Quitting agterm leaves every pane's process running, and the next launch
reattaches to it. A restart or shutdown of the Mac ends those processes, so
agterm records each pane's command at quit and starts it again at the next
launch. For Claude Code, `zsh/claude-resume.zsh` makes that replay resume the
tab's conversation, not start a new one. Each tab keeps one conversation:
`claude` there always continues it, and after `/clear` or `/resume` a reboot
brings back the conversation from before them. `command claude` starts a
conversation outside that rule. macOS does not open agterm
after a restart by itself: open it, or keep "Reopen windows when logging back
in" selected in the restart dialog. A force quit or a power loss records
nothing, and those panes start a plain shell.

The Settings window writes `~/Library/Application Support/agterm/settings.json`;
`make config-agterm` puts the tracked keys back. After you change a setting
in the window, copy its key into `agterm/settings.json`, or the next
`make update` reverts it. agterm reads the file only at launch. When
`make config-agterm` or `make update` changes it, restart agterm before you
change anything in the window: otherwise the window writes the values agterm
loaded back over the merge. In Live sessions mode a restart keeps every pane
running.
If agterm ran on this Mac before the first bootstrap, it has already written
`~/.config/agterm/ghostty.conf` and `keymap.conf`: `FORCE=1 make config-agterm`
backs them up and puts the links in their place. Help ▸ Install Agent Status
Hooks… finds its block already in `zsh/zshrc` and does not change the file.

Herdr keeps its terminals alive across a quit of the app. After a restart of
the Mac, each terminal gets a plain shell in its last folder, and Herdr does
not run the program again. `zsh/herdr.zsh` resumes Claude Code there: the
first prompt of that shell runs `claude --resume` with the conversation that
was open at the restart and the arguments it started with, `cc` included. This
also works after `/clear` or `/resume`. A new `claude` in a pane starts a new
conversation, as before. A conversation that ended before the restart does
not come back, and Herdr does not reopen a pane that you closed. The resume
needs the SessionStart hook from `make config-claude`.

Then look at what this machine has that no manifest declares:

```bash
make inventory
```

For each entry decide where it belongs: `Brewfile` if every machine should get
it, `Brewfile.local` if only this one — or nowhere, in which case:

```bash
make cleanup                     # Homebrew lists what it would remove and asks
FORCE=1 make cleanup             # skip the question
```

It reads `Brewfile` and `Brewfile.local` together, so software declared for this
machine only is safe. It is never part of `make update`: a package missing from
a manifest is far more often an oversight than a decision.

To reinstall configuration without touching packages:

```bash
make config-install              # everything
make config-nvim                 # one unit
```

## Commands

| Command | Purpose |
| --- | --- |
| `make help` | Every target, with the units and the `FORCE`/`DRY_RUN` switches |
| `make bootstrap` | Full provisioning: brew, tools, config, doctor, marker |
| `make bootstrap-brew` | Apply `Brewfile` and, when present, `Brewfile.local` |
| `make bootstrap-tools` | Pinned NVM and Node |
| `make config-install` | Install every configuration unit |
| `make config-<unit>` | Install one unit |
| `make update` | Refresh, reapply manifests, upgrade, then doctor |
| `make doctor` | What the manifests declare and this machine lacks |
| `make inventory` | What this machine has and no manifest declares |
| `make cleanup` | Uninstall what no manifest declares (`FORCE=1` skips the prompt) |
| `make git-check` | Active `user.name`/`user.email` and their sources |
| `make test` | Shell integration and regression tests |

Units: `dev-dirs`, `git`, `ssh`, `zsh`, `nvim`, `wezterm`, `agterm`, `gh`,
`starship`, `docker`, `claude`.

## Safety

- `DRY_RUN=1` prints mutation commands instead of running them.
- Existing configuration is never replaced by default; a conflict fails its own
  step and the whole run, but not the steps after it.
- `FORCE=1` backs the conflicting file up to a timestamped sibling first, and
  for `make cleanup` it skips Homebrew's confirmation.
- `make cleanup` is the only command that uninstalls. It refuses to run if the
  combined manifest comes out empty, which would otherwise strip the machine.
- The work Git identity is never created from the example: a placeholder
  address would satisfy `useConfigOnly` and author commits as itself. Until you
  write `~/.config/git/gitconfig-work`, Git refuses commits under `~/Dev/Work`
  and doctor warns.
- Docker config, agterm settings and Claude settings are merged with `jq`
  rather than replaced, because other tools write to those files too. Unrelated keys survive, and a
  file that does change is backed up first. A directory or a broken link in
  their place fails the merge, and `FORCE` does not move it.

## Machine-specific software

This repository is public, so software belonging to one machine is never
tracked. Declare it in the gitignored siblings; bootstrap, update, and doctor
read them automatically when present:

| File | Holds |
| --- | --- |
| `Brewfile.local` | extra `tap`/`brew`/`cask` lines for this machine |
| `setup/cask-apps.local.tsv` | `cask-token<TAB>/Applications/Name.app` |
| `setup/manual-checks.local.tsv` | `app<TAB>Display Name<TAB>/Applications/Name.app` |
| `~/.ssh/config.local` | every `Host` entry: names, addresses, jump hosts |

`make test` fails if machine-specific casks or an application inventory
reappear in the tracked manifests.

## What doctor reports

Required failures: missing taps, formulae, or casks; a wrong Node version;
missing tracked configuration; a socket-buffer LaunchDaemon that is not
installed, or buffers below its values; a work Git identity still holding the template's
placeholder address, or one symlinked into this repository instead of living in
`~/.config/git` — that would put a work address and the signing keys inside a
public checkout. Warnings: available upgrades, unsupported manual
applications, authentication state, and a manual CLI that is not installed yet —
those ship their own installers, so their absence must not fail a first run. A
manual CLI that *is* installed but fails its probe stays a required failure.

For casks, doctor accepts either a Homebrew receipt or the expected application
bundle from `setup/cask-apps.tsv`, so an app installed by hand is not
reinstalled just to change package-manager ownership. When a cask has a row
there, its bundle must hold `Contents/Info.plist`, even when Homebrew has a
receipt for it: a failed cask upgrade can leave the receipt over an empty
directory. `brew bundle` does not reinstall a cask with a receipt, so
`brew reinstall --cask <token>` puts that app back.

Files other tools also write — `~/.docker/config.json`, agterm's
`settings.json` and `~/.claude/settings.json` — are merged rather than replaced, and doctor checks
that the tracked keys are present rather than that the file matches exactly.
Docker registry credentials, plugin directories and Claude hooks you added
yourself survive, on any event. A hook this repository installed and later
changed or renamed on the same event replaces its old copy instead of running
twice.
Installing also removes symlinks under `~/.claude` that point into this
repository at a file it no longer has, so a renamed hook does not linger on
other machines. Links pointing anywhere else are yours and are left alone.

## Configuration destinations

| Source | Target |
| --- | --- |
| `git/gitconfig` | `~/.config/git/config` |
| `git/gitconfig-personal` | `~/.config/git/gitconfig-personal` |
| `ssh/config` | `~/.ssh/config` |
| `zsh/zshrc` | `~/.zshrc` |
| `nvim/` | `~/.config/nvim` |
| `wezterm.lua` | `~/.wezterm.lua` |
| `launchd/dev.kalinichenko.unix-socket-buffers.plist` | `/Library/LaunchDaemons/` (copied with `sudo`, root-owned) |
| `agterm/ghostty.conf` | `~/.config/agterm/ghostty.conf` |
| `agterm/keymap.conf` | `~/.config/agterm/keymap.conf` |
| `agterm/settings.json` | `~/Library/Application Support/agterm/settings.json` (merge) |
| `starship/starship.toml` | `~/.config/starship.toml` |
| `docker/config.json` | `~/.docker/config.json` (merge) |
| [craft-skills](https://github.com/kalinichenko88/craft-skills) | the `craft` Claude Code plugin: global prompt and the shared skills, as `github`, `review-loop`, `docker` |
| `claude/skills/*` | `~/.claude/skills/*` |
| `claude/hooks/*.sh` | `~/.claude/hooks/*.sh` |
| `claude/statusline-command.sh` | `~/.claude/statusline-command.sh` |
| `claude/settings-fragment.json` | `~/.claude/settings.json` (merge: hooks, status line, no session link in commits) |
| — | `~/Dev/Personal`, `~/Dev/Work`, `~/Dev/Open Source` (created once) |

The plain symlinks in that table are rows in `setup/links.tsv`, which is what
both `make config-install` and `make doctor` read.

Git switches identity by path: `~/Dev/Personal/` and `~/Dev/Open Source/` use
the tracked personal profile, `~/Dev/Work/` uses `~/.config/git/gitconfig-work`.
That file, and `~/.config/git/gitconfig-local` for signing and other overrides,
are written by hand from the `git/*.example` templates and live outside this
repository, never in `git/`. Every directory bootstrap creates has a matching
rule, and `make test` fails if one is ever added without it.

`gitconfig-local` is included after the directory rules, so a narrower
`includeIf` placed there wins — that is how one client's repositories under
`~/Dev/Work/<client>/` get their own address without naming the client here.

No email is set at the top level, and `user.useConfigOnly = true`. Outside
those directories Git refuses to commit rather than inventing
`user@hostname` — with more than one identity in play, a wrong address is
worse than an error. Set `user.email` in the repository, or clone it under
`~/Dev`.

Zsh loads every tracked module from `zsh/`, then the ignored `zsh/local.zsh`
exactly once, last. Shell behaviour — history, completion, keybindings, the
tab title — lives in `zsh/options.zsh`; there is no framework.

See [`nvim/README.md`](nvim/README.md) for Neovim plugins, keybindings, LSP, and
formatters. `gh/config.yml` holds public preferences only, applied with
`gh config set` rather than symlinked, because gh writes its own state into
that file. `gh auth login` keeps credentials outside this repository.

## Keeping the repository publishable

`.github/workflows/ci.yml` runs on every push to `main` and every pull request:
`shellcheck` over scripts, hooks, tests and fixtures; `make test` on macOS;
`gitleaks` over the working tree **and the full history**.

The same scan locally:

```bash
gitleaks dir . && gitleaks git .
```

`.gitignore` keeps out three classes of content: agent planning artefacts
(`.superpowers/`, `docs/superpowers/`), machine-local software manifests, and
machine-local shell, Git, and Claude state.

If a credential ever lands in a commit, rotate it first. Deleting it from the
working tree does not remove it from history, and rewriting published history
is a separate, deliberate decision.

## License

MIT
