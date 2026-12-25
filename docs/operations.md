# Operations

How bootstrap, update, inventory, cleanup and doctor work. The short path is in
the [README](../README.md).

## Bootstrap

`scripts/preinstall.sh` clones over **HTTPS on purpose**: the SSH key lives in
1Password, which the bootstrap installs from the `Brewfile` inside this
repository, so requiring SSH here would be a loop with no way in. Switching the
remote to SSH is the last step, after 1Password is signed in.

By hand, if you prefer:

```bash
xcode-select --install          # skip if already present
git clone https://github.com/kalinichenko88/dotfiles.git ~/Dev/Personal/dotfiles
cd ~/Dev/Personal/dotfiles
```

`INSTALL_HOMEBREW=1` is only needed when Homebrew is absent; installing it is
never inferred from a plain bootstrap request. Bootstrap runs in this order:

1. platform check — Apple Silicon macOS with Command Line Tools;
2. Homebrew, then `Brewfile` and `Brewfile.local` if present;
3. pinned NVM and the exact Node version;
4. the `~/Dev` project directories, then all configuration — `sudo` asks for
   your password once, to install the socket-buffer LaunchDaemon WezTerm needs;
5. strict `doctor` verification;
6. `~/.config/dotfiles/bootstrap-complete` — written only when step 5 passes;
   the run still exits non-zero when an earlier step failed.

Every tap a Brewfile declares is trusted first. Homebrew refuses to load a
formula or cask from an untrusted third-party tap, and `brew bundle` stops at
the first one, so declaring a tap here is what authorizes it — no separate
`brew trust` run.

The platform check and the Homebrew install end the run when they fail: without
Homebrew there is nothing to continue. After them, a step that fails does not
abandon the ones after it. Bootstrap names the
failure, keeps going, then lists everything that needs attention and exits
non-zero, so one stubborn cask cannot leave the shell and editor unconfigured.

Software already installed by hand usually does not stop the run either:
`brew bundle install` adopts an existing `/Applications/Name.app`. Note that it
adopts even when the installed version differs from the cask's, and records the
cask's version — so an adopted app that is behind looks current to
`brew upgrade`. `brew reinstall --cask <token>` fixes that one. Adoption does
fail when the existing bundle's files cannot be re-permissioned (`chmod ...
Operation not permitted`); move that app to the Trash and rerun, or keep the
copy you have. `doctor` accepts that copy when `setup/cask-apps.tsv` has a row
for the cask, and reports the cask as missing when it has none.

The run prints the checklist from `setup/manual-checks.tsv` — the CLIs that ship
with their own installers. Install those, then log in using
[`setup/manual-apps.md`](../setup/manual-apps.md). On first Neovim launch,
install the parsers listed in [`nvim/README.md`](../nvim/README.md).

## Conflicts

If an unmanaged file already sits at a target path, that unit fails and names
it. Inspect it, then rerun with backups enabled:

```bash
FORCE=1 make config-install     # moves each conflict to <name>.backup.<timestamp>
FORCE=1 make config-ssh         # or just the unit that was named
```

The merged files — Docker config, agterm settings and Claude settings — take no
`FORCE`. When one of them is a directory or a broken link, move it away by hand
and rerun.

## Update

`make update` fast-forwards this checkout, refreshes Homebrew, reapplies both
Brewfiles, the pinned NVM and Node versions and every configuration unit, upgrades
packages, and finishes with a `doctor` pass. A step that fails is recorded and
the run continues, the same way bootstrap behaves: an offline `brew update` must
not cost this machine the configuration it was about to apply. It applies
everything that pass then verifies, so a pull that bumps any manifest needs no
second command. Casks that update themselves are left alone — Homebrew skips
them by design, and this repository does not use `--greedy`.

To reinstall configuration without touching packages:

```bash
make config-install              # everything
make config-nvim                 # one unit
```

## Inventory and cleanup

After an update, look at what this machine has that no manifest declares:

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

Cleanup also resets Homebrew's trust store. The taps that the two files declare
stay trusted; trust that you gave by hand to anything else is removed.

## Safety

- `DRY_RUN=1` prints mutation commands instead of running them.
- Existing configuration is never replaced by default; a conflict fails its own
  step and the whole run, but not the steps after it.
- `FORCE=1` backs the conflicting file up to a timestamped sibling first, and
  for `make cleanup` it skips Homebrew's confirmation.
- `make cleanup` is the only command that uninstalls. It refuses to run if the
  combined manifest declares no formula and no cask, which would otherwise strip
  the machine.
- The work Git identity is never created from the example: a placeholder
  address would satisfy `useConfigOnly` and author commits as itself. Until you
  write `~/.config/git/gitconfig-work`, Git refuses commits under `~/Dev/Work`
  and doctor warns.
- Docker config, agterm settings and Claude settings are merged with `jq`
  rather than replaced, because other tools write to those files too. See
  [Merged files](configuration.md#merged-files).

## Machine-specific software

This repository is public, so software belonging to one machine is never
tracked. Declare it in the gitignored siblings; bootstrap, update, and doctor
read them automatically when present. SSH hosts go into `~/.ssh/config.local`,
outside the repository, which `ssh/config` includes:

| File | Holds |
| --- | --- |
| `Brewfile.local` | extra `tap`/`brew`/`cask` lines for this machine |
| `setup/cask-apps.local.tsv` | `cask-token<TAB>/Applications/Name.app` |
| `setup/manual-checks.local.tsv` | `app<TAB>Display Name<TAB>/Applications/Name.app` |
| `~/.ssh/config.local` | every `Host` entry: names, addresses, jump hosts |

`make test` fails if an application inventory, or a machine-specific cask that
the test lists by name, reappears in the tracked manifests.

## What doctor reports

Required failures: missing taps, formulae, or casks; a wrong Node version;
missing tracked configuration; a socket-buffer LaunchDaemon that is not
installed, or buffers below its values; a work Git identity still holding the
template's placeholder address, or one symlinked into this repository instead of
living in `~/.config/git` — that would put a work address and the signing keys
inside a public checkout. Warnings: available upgrades, unsupported manual
applications, authentication state, the gh preferences and the Claude plugin
while `gh` or `claude` is not installed, and a manual CLI that is not installed
yet —
those ship their own installers, so their absence must not fail a first run. A
manual CLI that *is* installed but fails its probe stays a required failure.

For casks, doctor accepts either a Homebrew receipt or the expected application
bundle from `setup/cask-apps.tsv`, so an app installed by hand is not
reinstalled just to change package-manager ownership. When a cask has a row
there, its bundle must hold `Contents/Info.plist`, even when Homebrew has a
receipt for it: a failed cask upgrade can leave the receipt over an empty
directory. `brew bundle` does not reinstall a cask with a receipt, so
`brew reinstall --cask <token>` puts that app back.

For the merged files, doctor checks that the tracked keys are present rather
than that the file matches exactly; see
[Merged files](configuration.md#merged-files).
