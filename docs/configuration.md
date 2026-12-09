# Configuration

Where each tracked file goes, and how the tools that use it behave. The short
path is in the [README](../README.md).

## Destinations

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
both `make config-install` and `make doctor` read. The two exceptions are
`claude/skills/*` and `claude/hooks/*.sh`: both commands go through each entry
of those folders instead.

## Merged files

`~/.docker/config.json`, agterm's `settings.json` and `~/.claude/settings.json`
are merged with `jq` rather than replaced, because other tools write to those
files too. Unrelated keys survive, and a file that does change is backed up
first. A directory or a broken link in their place fails the merge, and `FORCE`
does not move it. Doctor checks that the tracked keys are present rather than
that the file matches exactly.

Docker registry credentials, plugin directories and Claude hooks you added
yourself survive, on any event. The one exception is a hook whose entry names
`$HOME/.claude/hooks/`: that entry counts as this repository's, so on an event
the fragment declares, it goes when the fragment does not hold it. Keep your
own hooks in another folder. A hook this repository installed and later
changed or renamed on the same event replaces its old copy instead of running
twice. Installing also removes symlinks under `~/.claude` that point into this
repository at a file it no longer has, so a renamed hook does not linger on
other machines. Links pointing anywhere else are yours and are left alone.

## Git identity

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
worse than an error. Set `user.email` in the repository, or clone it under one
of those three directories.

## Zsh, Neovim, and GitHub CLI

Zsh loads every tracked module from `zsh/`, then the ignored `zsh/local.zsh`
exactly once, last. Shell behaviour — history, completion, keybindings, the
tab title — lives in `zsh/options.zsh`; there is no framework.

See [`nvim/README.md`](../nvim/README.md) for Neovim plugins, keybindings, LSP,
and formatters. `gh/config.yml` holds public preferences only, applied with
`gh config set` rather than symlinked, because gh writes its own state into
that file. `gh auth login` keeps credentials outside this repository.

## WezTerm

WezTerm keeps its panes in a background mux server: Cmd+Q detaches, and the next
launch brings back every window, split and running process (a reboot does not).
`wezterm@nightly` is one of the casks `make update` skips. After reinstalling it
by hand, run `pkill -f wezterm-mux-server` — closing every session — if the new
build fails to connect to the server the old one started.

With many panes, a window can attach to the server and show every tab empty:
macOS sockets buffer only 8 KB, and the window and the server block each other.
`make config-wezterm` installs a LaunchDaemon that raises the buffer at every
boot, through `sudo`; afterwards, quit and reopen only the window.

## agterm

agterm runs in Live sessions mode (`restoreMode` in `agterm/settings.json`).
Quitting agterm leaves every pane's process running, and the next launch
reattaches to it. A restart or shutdown of the Mac ends those processes, so
agterm records each pane's command at quit and starts it again at the next
launch. For Claude Code, `zsh/claude-resume.zsh` makes that replay resume the
tab's conversation, not start a new one. Each tab keeps one conversation:
`claude` there always continues it, and after `/clear` or `/resume` a reboot
brings back the conversation from before them. `command claude` starts a
conversation outside that rule. macOS does not open agterm after a restart by
itself: open it, or keep "Reopen windows when logging back in" selected in the
restart dialog. A force quit or a power loss records nothing, and those panes
start a plain shell.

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

## Herdr

Herdr keeps its terminals alive across a quit of the app. After a restart of
the Mac, each terminal gets a plain shell in its last folder, and Herdr does
not run the program again. `zsh/herdr.zsh` resumes Claude Code there: the
first prompt of that shell runs `claude --resume` with the conversation that
was open at the restart and the arguments it started with, `cc` included. This
also works after `/clear` or `/resume`. A new `claude` in a pane starts a new
conversation, as before. A conversation that ended before the restart does
not come back, and Herdr does not reopen a pane that you closed. The resume
needs the SessionStart hook from `make config-claude`.
