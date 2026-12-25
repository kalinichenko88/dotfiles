# CLAUDE.md

Guidance for Claude Code working in this repository. User-facing install and
update instructions live in [README.md](README.md) and
[docs/operations.md](docs/operations.md) — do not restate those instructions
here.

## Repository Overview

Personal macOS dotfiles: configuration for Git, Zsh, Neovim, WezTerm, agterm,
GitHub CLI, Starship, Docker, and Claude Code, plus the scripts that provision and
verify a workstation. Most of it is configuration symlinked into place;
`scripts/` is the only real code.

**This repository is public.** Never track secrets, hostnames, personal
application inventories, or agent planning documents (specs, plans, review
diffs). Machine-specific software belongs in the gitignored `Brewfile.local`,
`setup/cask-apps.local.tsv`, and `setup/manual-checks.local.tsv`.

## Code Layout

- `scripts/preinstall.sh` — runs *before* this repository exists locally, piped
  from raw.githubusercontent. Command Line Tools, then an **HTTPS** clone: the
  SSH key comes from 1Password, which the bootstrap installs from the Brewfile
  in here, so requiring SSH to clone would be a loop. Never change it to `git@`.
- `scripts/bootstrap.sh {all|brew|tools|config [unit]|update|cleanup|units}` —
  the only thing that writes anything. Steps run through `run_step`: a failure is recorded,
  the run continues, and `report_failed_steps` exits non-zero at the end. Note
  that `run_step` suspends `set -e` inside the function it calls, so a function
  invoked that way must return non-zero explicitly where it matters (see
  `verify_target`, which would otherwise write its marker after doctor failed).
  `cleanup` is the only subcommand that uninstalls; it feeds `brew bundle
  cleanup` the tracked and `.local` manifests concatenated, because pointing it
  at the tracked file alone would remove everything the machine declares for
  itself, and it refuses outright if that combined manifest is empty.
- `scripts/doctor.sh` — read-only verification, exit 1 on required failures
- `scripts/inventory.sh compare` — read-only drift report, the reverse of doctor
- `scripts/lib/common.sh` — shared with doctor and inventory: `dotfiles_manifest`
  (tracked manifest plus its `.local` sibling), `dotfiles_links` (the symlink
  table), `dotfiles_brewfile_records` (the one Brewfile parser),
  `dotfiles_make_tmp`, `dotfiles_run_with_timeout` (macOS ships no `timeout(1)`;
  without it a hanging auth probe hangs doctor), `dotfiles_launch_daemon_sysctls`
  and `dotfiles_sysctl_reaches` (one test of a daemon's values for bootstrap and
  doctor), and `DOTFILES_LAUNCH_DAEMONS_DIR`
  — `/Library/LaunchDaemons` only when the target home is `$HOME`, empty for any
  other, so tests and other target homes never reach the system-wide step
- `scripts/lib/install.sh` — the functions that write configuration: link,
  backup, prune, dry run, and `dotfiles_merge_json` (tracked JSON into a file
  other tools also write). Only `bootstrap.sh` sources it, after `common.sh`;
  doctor and inventory must not
- `setup/links.tsv` — `unit`, `label`, `source`, `target-under-home`. bootstrap
  installs these rows, doctor verifies the same rows. A new symlinked config is
  a line here, not an edit in two scripts.
- `tests/*_test.sh` — plain bash, run by `make test`. Fixtures: stub executables
  in `tests/fixtures/bin`, recorded transcript commands in
  `tests/fixtures/hook-commands`, recorded `claude plugin list --json` output in
  `tests/fixtures/claude-plugin-list.json`, and a `settings.json` as agterm
  writes it in `tests/fixtures/agterm-settings.json`

Config units for `make config-<unit>`: `dev-dirs`, `git`, `ssh`, `zsh`, `nvim`,
`wezterm`, `agterm`, `gh`, `starship`, `docker`, `claude`. The ordered list lives once, in
`CONFIG_UNITS` in `scripts/bootstrap.sh`; the Makefile and the tests ask for it
with `./scripts/bootstrap.sh units`. `make help` is generated the same way — from
the `## description` on each target — and `tests/make_interface_test.sh` fails on
a target that carries none, so an entry point cannot ship undiscoverable. A unit with a `config_<unit>` function runs
it; anything else is defined entirely by its rows in `setup/links.tsv`.

CI (`.github/workflows/ci.yml`) runs shellcheck, `make test` on macOS, and
gitleaks over the commits of each push and pull request.

## Invariants the tests enforce

Breaking any of these fails `make test`, so fix the cause rather than the test:

- `git/gitconfig` must set `useConfigOnly = true` and must **not** set a
  top-level `email`. Identity comes only from `includeIf`.
- Every directory `config_dev_dirs` creates needs a matching `includeIf` rule.
- The tracked `Brewfile` and `setup/cask-apps.tsv` must stay free of
  machine-specific casks; `setup/manual-checks.tsv` must contain no `app` rows.
- `Brewfile.local` and the `.local` TSVs must stay untracked.
- Tracked Zsh files must contain no absolute `/Users/<name>` paths, and no
  pinned `python@<version>` — the PATH entry is globbed so a Brewfile bump
  needs no edit.
- The tracked Zsh files put nothing ahead of nvm's Node in PATH, the optional
  app directories at the end of `path.zsh` aside. `nvm use` replaces its own
  entry in place, so a directory ahead of it shadows every version it selects.
  Installers append PATH lines to `~/.zshrc`, the symlink to `zsh/zshrc`: one
  put `~/.local/bin`, with another tool's `node` link, first. Such a line goes
  to `zsh/local.zsh`.
- Every tap the `Brewfile` declares must be passed to `brew trust --tap` before
  `brew bundle` runs. Homebrew refuses untrusted third-party taps and bundle
  aborts on the first one, which blocks a first run entirely. `cleanup` must
  mark the same taps `trusted: true` in the manifest it generates: `brew bundle
  cleanup` resets the trust store to what that file declares (#74).
- A failing config unit must not stop the units after it: `ssh` precedes `zsh`,
  and stopping there leaves a new machine with no shell configuration.
- Inside a unit, a refused link, JSON merge, gh preference or project
  directory fails the unit but does not skip the steps after it: a refused
  link still lets the merge and the plugin install run, and a refused row does
  not hide behind a later one that succeeds. The one
  exception is a failed Claude settings merge, which stops the plugin install:
  the plugin CLI writes the same `settings.json`.
- Configuring a target home other than `$HOME` must not touch the machine: no
  `sudo` call, and gh writes through `GH_CONFIG_DIR` into the target home, not
  the developer's own `~/.config/gh` (#39).
- `wezterm.lua` must not register a `format-tab-title` handler. WezTerm
  converts every tab to Lua on each title or progress change, and a dozen busy
  Claude Code tabs kept the GUI's main thread at 100%: the window stopped
  taking input after a resize.

Two rules that look like redundancy but are not:

- `~/.docker/config.json`, `~/.claude/settings.json` and agterm's
  `~/Library/Application Support/agterm/settings.json` are **merged**
  (`dotfiles_merge_json`), never copied. `~/.config/gh/config.yml` is applied
  with `gh config set` and never symlinked, for the same reason: gh writes its
  own state into it, and a symlink made the repository dirty on first use. Other tools write to each — `docker
  login` stores registry credentials there, the user may have their own
  Claude hooks, and agterm's Settings window rewrites its whole file
  atomically, which would replace a symlink with a plain file. Doctor checks
  `contains`, not equality, for the same reason (`check_merged_json`).
  Turning any of them back into a copy or an equality check destroys user state and
  leaves doctor with no state that can ever be green — and so does jq's plain
  `*`, which replaces arrays whole and deleted another tool's `PreToolUse` hook.
- A manual-install CLI that is missing is a **warning**; one that is installed
  but fails its probe is a failure. Bootstrap only prints the checklist for
  those tools, so making absence a failure means a first run can never finish.

## Architecture

### Git identity

Conditional includes switch identity by repository location:

- `git/gitconfig` — `includeIf` directives, `user.name`, `useConfigOnly`, no email
- `git/gitconfig-personal` — email for `~/Dev/Personal/*` and `~/Dev/Open Source/*`
- `~/.config/git/gitconfig-work` — email for `~/Dev/Work/*`. **Never created by
  bootstrap**: a placeholder satisfies useConfigOnly, so Git would author work
  commits as it. Absent is the safe state — Git refuses instead.
- `~/.config/git/gitconfig-local` — GPG and signing overrides, also hand-written

Outside those three directories Git refuses to commit rather than inventing
`user@hostname`. With a personal and a work address in play, a wrong author is
worse than an error, so "Author identity unknown" there is correct behaviour.

### Zsh

`zsh/zshrc` sources every `zsh/*.zsh` alphabetically, then the gitignored
`zsh/local.zsh` exactly once, last. There is **no framework** — Oh My Zsh was
removed because starship already owned the prompt and its `git` plugin silently
overrode aliases declared in `aliases.zsh`.

- `aliases.zsh` — git, nvim, and claude shortcuts, each also under its Russian-layout spelling (`cc` and `сс`)
- `claude-resume.zsh` — a `claude` wrapper copied unchanged from agterm's
  cookbook; see agterm below
- `herdr.zsh` — inside Herdr only, replaces that wrapper; see Herdr below
- `options.zsh` — history, `setopt` list, `bindkey -e` (without it zsh infers vi
  mode from `$EDITOR`), `compinit`, the tab title
- `path.zsh` — Homebrew shellenv, NVM, optional app-bundled CLIs
- `starship.zsh` — prompt, loaded last

`options.zsh` adds Homebrew's function directory to `fpath` itself rather than
depending on `path.zsh` loading first.

### Neovim

Neovim 0.11+ with lazy.nvim.

```
nvim/
├── init.lua              # requires core/*, plugin, command
└── lua/
    ├── plugin.lua        # lazy.nvim bootstrap
    ├── command.lua       # CopyRelPath, CopyFileName, CopyGitBranch
    ├── autocommands.lua
    ├── core/             # options.lua, keymaps.lua, filetypes.lua
    └── plugins/          # one file per plugin, auto-imported
```

1. Uses `vim.lsp.config()` (0.11+), not `require('lspconfig').setup()`
2. TreeSitter uses the rewrite API — `require('nvim-treesitter').install()` plus
   manual highlight autocmds
3. Format-on-save via conform.nvim; Prettier is disabled in ts_ls and eslint to
   avoid conflicts
4. Theme follows macOS appearance on startup and every `FocusGained`
5. Leader is Space
6. Word wrap auto-enabled for `markdown` and `text`

To add a plugin: create `nvim/lua/plugins/<name>.lua` returning a lazy.nvim
spec, then restart. See [nvim/README.md](nvim/README.md) for plugins,
keybindings, Mason/LSP, and formatters.

### Claude Code prompt, skills, and hooks

The global prompt and the skills colleagues share — `github`, `review-loop`,
`docker` and others — are not here. They are the `craft` plugin of the
`kalinichenko` marketplace in
[kalinichenko88/craft-skills](https://github.com/kalinichenko88/craft-skills),
for Claude Code and Codex alike, and `config_claude` installs it with `claude
plugin marketplace add` and `claude plugin install`. Settings alone would not
do: a plugin named only in `settings.json` is registered and never installed.
Both commands are no-ops once done, so `config_claude` — and
through it `make update` — also runs `claude plugin update`, which refreshes
the marketplace and moves the plugin to its latest version. The symlinked
`CLAUDE.md` it replaces updated with every pull; without that step a machine
would stay on its first install for good. Doctor reads `claude plugin list --json` back and fails on a plugin that is
absent or disabled; a missing `claude` is a warning, since bootstrap only skips
the plugin then. The repository and plugin names live once, in
`scripts/lib/common.sh`, which adds the repository by its old name,
`agent-skills`, and says why.

`claude/skills/*` symlink to `~/.claude/skills/`, `claude/hooks/*.sh` to
`~/.claude/hooks/`, and `claude/statusline-command.sh` to `~/.claude/`.
`claude/settings-fragment.json` holds everything merged into
`~/.claude/settings.json` — hooks, the status line and `attribution` together —
in one `jq` pass, because a second merge into the same file backs up what the
first just wrote. Unrelated keys survive, and so do other tools' hooks on the
events the fragment declares: an array gains the tracked entries instead of
being replaced. An entry naming a hook under `$HOME/.claude/hooks/` belongs to
this repository, so a hook whose timeout changed or that was renamed replaces
its old copy — on an event the fragment still declares; a hook moved to another
event, or an event dropped from the fragment, leaves its old entry behind. A
file that changes is backed up first; no `FORCE=1` is needed.
`attribution.commit` and `attribution.pr` are empty strings, so Claude Code adds
no `Co-Authored-By` trailer to a commit and no attribution line to a pull
request. The plugin's rules forbid the trailer too, but only a setting holds every
time. `attribution.sessionUrl` is `false` there on purpose: the trailer
Claude Code adds to commits links a session transcript, and a public repository
would carry that link forever while the transcript's visibility stays a toggle.

Installing then prunes dangling links in `~/.claude` and its skills and hooks
directories with `dotfiles_prune_orphan_links`, so renaming a hook — or moving
the prompt and the `github`, `docker` and `typescript-conventions` skills
into the plugin — does not leave the old link
behind on every other machine; links pointing outside this repository are the
user's own and are never touched.

- Hook `check-docs-before-push` — PreToolUse hook that blocks `git push`
  until CLAUDE.md and README.md have been reviewed, using a temp flag keyed to
  the **session alone** so the next push passes however it is worded — a retry
  rarely repeats the denied text, and the one after a README fix commits it on
  the way. That is safe only because heredoc bodies are dropped before the
  match: a document that writes `git push` at the start of a line is never
  denied, so it cannot spend the review the next real push owes
- Hook `herdr-claude-session` — SessionStart hook for `zsh/herdr.zsh`: it
  writes the conversation's id to `CLAUDE_HERDR_SESSION_FILE`, and nothing to
  stdout, which SessionStart adds to the conversation

### WezTerm

Single-file `wezterm.lua`: dark/light switching on macOS appearance,
Cmd+Shift+arrow and Cmd+Shift+| pane splits, and Monaco DemiBold with Menlo and
Nerd Font fallbacks. Tabs show the title the last program set — see the
invariant above for why there is no custom handler. zsh sets it to the current
directory at every prompt, through a `precmd` hook in `options.zsh`, so a
command that sets no title of its own (`ssh`, `make`) shows the directory too.
Without the hook the tab goes blank after Claude Code exits: Claude Code clears
the title to an empty string, and WezTerm falls back to the process name only
while no program has set a title.

The GUI connects to a unix-domain mux server (`default_gui_startup_args`), so
Cmd+Q detaches and the next launch reattaches every window, split and running
process; closing a tab still kills it, and a reboot loses everything. Panes take
their environment from that server, which has no `wezterm.gui` and outlives
appearance changes, so nothing appearance-dependent belongs in
`set_environment_variables` — the delta pager in `git/gitconfig` reads
`defaults` itself. A server started before a WezTerm reinstall keeps running the
old build; `pkill -f wezterm-mux-server` ends it and every session in it.

macOS gives a unix stream socket 8 KB of buffer. A window attaching with a dozen
panes fills both directions at once, and client and server then wait on each
other forever: the new window shows its tabs with empty panes (#44). So the
`wezterm` unit also installs `launchd/dev.kalinichenko.unix-socket-buffers.plist`,
a LaunchDaemon that raises `net.local.stream.sendspace` and `recvspace` to 64 KB
at every boot. It goes into `/Library/LaunchDaemons` through `sudo` — the only
step in bootstrap that does — and only when the target home is `$HOME`.
Doctor requires both the installed copy and the values in effect: `sysctl -w`
alone passes until the next boot. Bootstrap skips the step on the same test:
a copy whose load failed leaves the buffers at 8 KB, and the next run loads it
again (#52). Neither checks that launchd has the job loaded. `launchctl print`
finds it loaded after its one run, whatever that run did. A copy whose load
failed while the values were raised by hand loads at the next boot. A service
that is disabled loads neither at boot nor through bootstrap; doctor reports
it after the boot that drops the values.

### agterm

`agterm/ghostty.conf` is symlinked to `~/.config/agterm/ghostty.conf`: Ghostty
keys for agterm only. Font, theme and the rest of the Settings window are in
`agterm/settings.json`, merged, and agterm applies them after `ghostty.conf`.
`agterm/keymap.conf` is symlinked the same way. agterm writes either file only
when it is absent, and its Edit Config and Edit Keymap open `$EDITOR` on the
path, so the links stay links. `hooks.conf` and `restore-denylist.conf` hold
only agterm's seeded defaults, so neither is tracked.

`restoreMode` is `live`: each pane runs in a zmx daemon that outlives agterm.
A reboot ends the daemons; agterm then replays the command each pane ran at the
last clean quit, through `zsh -lic`. A replayed bare `claude` starts a new
conversation, so `zsh/claude-resume.zsh` wraps `claude` and ties each tab's
conversation to `AGTERM_SESSION_ID`: `--session-id` the first time, `--resume`
after that. It must be a function, not an alias: the replay quotes every word,
which stops alias expansion but not function lookup. Do not edit the vendored
body; take a new upstream revision instead.

`zsh/zshrc` carries agterm's agent-status block itself, with a `$HOME` path.
agterm's Install Agent Status Hooks writes through the `~/.zshrc` symlink and
appends the block, with an absolute path, to a file that lacks its begin
marker `# >>> agterm agent-status >>>`. With the marker present it leaves the
file alone. Do not move the block to `zsh/local.zsh`: the next install puts it
back in `zshrc`.

One conversation per tab is the
recipe's design and was kept on purpose: `claude` in a tab always resumes it,
and a reboot after `/clear` or `/resume` brings back the earlier conversation.
A wrapper with a SessionStart hook that tracks the current conversation was
considered and declined for agterm; Herdr uses one, below.

### Herdr

Herdr's core keeps each terminal alive and its address in `HC_TERMINAL_ID`.
A lost terminal (a reboot, a core crash) gets a shell in its last folder with
the same address. Herdr never runs the original command again, so nothing
replays `claude` the way agterm does. `zsh/herdr.zsh` therefore defines its
own `claude` when `HC_TERMINAL_ID` is set and `CLAUDECODE` is not:

- Before claude starts, a mark under `$XDG_STATE_HOME/claude-herdr/<address>`
  records the folder and the quoted arguments. The SessionStart hook
  `herdr-claude-session` writes the conversation's id beside it.
- An `always` block removes the mark however claude ends, Ctrl+C included.
  Only a shell that dies with claude still in it leaves a mark behind.
- A one-shot `precmd` in the next shell at that address finds the mark and
  runs `claude --resume <id>` with the recorded arguments.

The `CLAUDECODE` guard keeps the shells that Claude Code starts out of it: a
`claude -p` from a tool would overwrite the terminal's mark, and then remove
it. A claude that runs inside the conversation by another way still inherits
`CLAUDE_HERDR_SESSION_FILE`. It starts as `startup`, and the hook keeps the
id it already wrote; the wrapper removes that file before its own start.
`tests/zsh_test.sh` plays the reboot: its stub claude runs the real hook, then
kills its own shell.

### ssh-remote

Nothing of it is on `main`. The `ssh()` wrapper, `zsh/ssh-remote.zsh`, the
vendored mini.nvim bundle, the `make ssh-remote-*` targets, and the WezTerm
`ssh_host` tab title all live on the unmerged `feat/ssh-remote-nvim` branch.
Do not look for them here.

## Conventions

- Lua is formatted by stylua on save, single quotes
- `.editorconfig` sets 2-space indentation and line endings for everything else
- Shell scripts must pass `shellcheck`. Two suppressions are legitimate and
  already used: `SC1091` for runtime-resolved `source` paths, and `SC2016` for
  single-quoted text that must reach its reader unexpanded — a jq program,
  where `$source` is a jq variable, or a `zsh -c` program and a literal `$HOME`
  in the tests. Anything else means fixing the code, not silencing the check.
- Tests are POSIX `[ ]` everywhere except the prefix match in
  `dotfiles_prune_orphan_links`, where `[[ ]]` replaces a four-line `case`.
  Every script here is `#!/bin/bash`, so that is a style choice, not a rule.

## Gitignored files

Never track any of these, and never suggest adding one to a commit:

| File | Why |
| --- | --- |
| `git/gitconfig-work` | Work email address — belt and braces; nothing writes it |
| `git/gitconfig-local` | GPG and signing keys — same |
| `zsh/local.zsh` | Per-host tweaks, hostnames |
| `~/.ssh/config.local` | SSH hosts, addresses, jump paths (outside the repo) |
| `Brewfile.local` | Software for this machine only |
| `setup/cask-apps.local.tsv` | Bundle paths for machine-local casks |
| `setup/manual-checks.local.tsv` | Personal application inventory |
| `docs/superpowers/`, `.superpowers/`, `.ralphex/` | Agent specs, plans, review diffs |
| `.claude/` | Local Claude state |

The two `git/` paths are never written by anything: the real files live at
`~/.config/git/gitconfig-work` and `~/.config/git/gitconfig-local`, hand-written
from the `*.example` templates. The ignore rules stay because an older bootstrap
did symlink them into this public repository, and `check_private_git_file` in
`scripts/doctor.sh` now fails on exactly that state. The `.local` manifests are
read automatically by bootstrap, update, and doctor — see `dotfiles_manifest` in
`scripts/lib/common.sh`.

## Troubleshooting

**Git identity not switching, or "Author identity unknown"**
Verify the repository sits under `~/Dev/Personal/`, `~/Dev/Work/`, or
`~/Dev/Open Source/`; nothing outside them gets an email. `make git-check`
shows the active address and which file supplied it.

**Zsh completion or history broken**
It all comes from `zsh/options.zsh`; there is no framework to blame.
`echo ${_comps[git]}` should print `_git`.

**Neovim LSP or formatting**
`:Mason` for servers, `:LspInfo` for attachment, `:ConformInfo` for formatters,
`:checkhealth nvim-treesitter` for parsers.
