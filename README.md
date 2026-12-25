# dotfiles

Reproducible macOS workstation setup for Apple Silicon: Homebrew packages,
pinned runtimes, and the configuration for Git, Zsh, Neovim, WezTerm, agterm,
GitHub CLI, Starship, Docker, and Claude Code.

It is one person's setup, public to read and to borrow from. A fork changes the
owner's name and address in `git/gitconfig` and `git/gitconfig-personal`, and
the repository URL in `scripts/preinstall.sh`, `tests/make_interface_test.sh`
and these docs.

A new Mac, or one that drifted, comes back to the state that the manifests
declare. Every command is idempotent and refuses to overwrite a file it does not
manage. `make doctor` names what the machine still lacks, `make inventory` names
what no manifest declares, and only `make cleanup` ever uninstalls anything.

## Install on a new Mac

```bash
curl -fsSL https://raw.githubusercontent.com/kalinichenko88/dotfiles/main/scripts/preinstall.sh | bash
```

`preinstall.sh` installs Apple's Command Line Tools, which provide `git`, and
clones this repository over HTTPS to `~/Dev/Personal/dotfiles`. When the
Command Line Tools are missing, it starts their installer: run it again after
the installer finishes. Then preview the bootstrap:

```bash
cd ~/Dev/Personal/dotfiles
DRY_RUN=1 INSTALL_HOMEBREW=1 make bootstrap    # prints every command, changes nothing
```

Read the preview, then apply it:

```bash
INSTALL_HOMEBREW=1 make bootstrap
```

`INSTALL_HOMEBREW=1` is needed only when Homebrew is absent. Bootstrap installs
Homebrew and the Brewfiles, the pinned NVM and Node, and every configuration
unit, then runs `doctor`. The platform check and the Homebrew install stop the
run when they fail. After them, a step that fails does not stop the steps after
it: the run lists every failure at the end and exits non-zero. When a unit
finds an unmanaged file at its target, it names the file. Inspect it, then
rerun that unit:

```bash
FORCE=1 make config-ssh          # moves the file to <name>.backup.<timestamp>
```

The merged files take no `FORCE`: see [Conflicts](docs/operations.md#conflicts).

After the run, install the CLIs from the checklist it prints, and log in with
[`setup/manual-apps.md`](setup/manual-apps.md). Once 1Password is signed in and
its SSH agent is on, switch the remote to SSH:

```bash
git remote set-url origin git@github.com:kalinichenko88/dotfiles.git
```

## Update an existing Mac

```bash
make update
```

It fast-forwards this checkout, refreshes Homebrew, reapplies both Brewfiles,
the pinned NVM and Node versions and every configuration unit, upgrades
packages, and finishes with a `doctor` pass.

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

Units: `dev-dirs`, `git`, `ssh`, `zsh`, `nvim`, `wezterm`, `agterm`, `gh`,
`starship`, `docker`, `claude`.

## Documentation

- [`docs/operations.md`](docs/operations.md) — bootstrap step by step, update,
  inventory and cleanup, software for one machine only, what doctor reports
- [`docs/configuration.md`](docs/configuration.md) — where each file goes, Git
  identity by folder, Zsh, WezTerm, agterm, Herdr, Claude Code
- [`nvim/README.md`](nvim/README.md) — Neovim plugins, keybindings, LSP, and
  formatters
- [`setup/manual-apps.md`](setup/manual-apps.md) — what is installed by hand,
  and the logins

## Development

```bash
make test                          # shell integration and regression tests
shellcheck scripts/*.sh scripts/lib/*.sh claude/*.sh claude/hooks/*.sh tests/*.sh tests/fixtures/bin/*
gitleaks git .                     # secrets in every commit
gitleaks dir .                     # secrets in the working tree, ignored files included
```

`.github/workflows/ci.yml` runs `shellcheck` and `make test` (on macOS) on
every push to `main` and every pull request, and gitleaks over the commits of
that push or pull request. [`CLAUDE.md`](CLAUDE.md) describes the code layout
and the reasons behind the invariants that `make test` enforces.

This repository is public. Software for one machine goes into the gitignored
`.local` files, and `.gitignore` also keeps out agent planning artefacts
(`.superpowers/`, `docs/superpowers/`) and machine-local shell, Git, and Claude
state. If a credential ever lands in a commit, rotate it first. Deleting it from
the working tree does not remove it from history, and rewriting published
history is a separate, deliberate decision.

## License

[MIT](LICENSE)
