#!/bin/bash

# The configuration units. Only bootstrap.sh sources this file, after common.sh
# and install.sh. It also defines run_step and CONFIG_UNITS, which this file
# uses.

announce_missing_git_identity() {
  local target
  target=$1

  dotfiles_path_exists "$target" && return 0
  # Deliberately not created from the example: a placeholder address satisfies
  # useConfigOnly, so Git would author commits as it instead of refusing. Git
  # ignores an includeIf whose path does not exist.
  dotfiles_info "not configured, commits there will be refused until you write it: $target"
}

# Per-event merge, not a wholesale replace: a user's hooks on events this
# repository does not declare have to keep firing.
install_claude_settings() {
  # One merge for the whole fragment: a second write into the same file would
  # back up the state the first one just produced, on a machine that had no
  # settings at all. The merge handles hooks and the status line alike, and
  # Claude Code expands the $HOME the fragment spells out, so a
  # public repository carries nobody's home directory.
  dotfiles_merge_json claude/settings-fragment.json \
    "$DOTFILES_TARGET_HOME/.claude/settings.json"
}

# Through the CLI, not the settings fragment: a plugin named only in
# settings.json is registered and never installed. Add and install are no-ops
# once done, so the update is what brings a machine to the plugin's latest
# version; it refreshes the marketplace itself. HOME aims all three at the
# target home like everything else this unit writes.
install_claude_plugin() {
  if [ "${DRY_RUN:-0}" != 1 ] && ! command -v claude >/dev/null 2>&1; then
    dotfiles_warn 'claude is unavailable; skipping its plugin'
    return 0
  fi
  dotfiles_run env HOME="$DOTFILES_TARGET_HOME" \
    claude plugin marketplace add "$DOTFILES_CLAUDE_MARKETPLACE" || return 1
  dotfiles_run env HOME="$DOTFILES_TARGET_HOME" \
    claude plugin install "$DOTFILES_CLAUDE_PLUGIN" || return 1
  dotfiles_run env HOME="$DOTFILES_TARGET_HOME" \
    claude plugin update "$DOTFILES_CLAUDE_PLUGIN"
}

config_dev_dirs() {
  local directory status=0
  # git/gitconfig selects the personal or work identity by these paths.
  for directory in Dev/Personal Dev/Work 'Dev/Open Source'; do
    if [ -d "$DOTFILES_TARGET_HOME/$directory" ]; then
      dotfiles_info "project directory already present: $directory"
      continue
    fi
    if dotfiles_run mkdir -p "$DOTFILES_TARGET_HOME/$directory"; then
      dotfiles_info "created project directory: $directory"
    else
      status=1
    fi
  done
  return "$status"
}

# Installs every symlink setup/links.tsv declares for one unit. A unit whose
# whole definition is symlinks needs no function of its own. Every row is
# tried, and any refused row fails the unit: a loop returns only the status of
# its last row, which hid a refused first one.
config_links() {
  local source target status=0
  while IFS=$'\t' read -r _ source target; do
    dotfiles_link "$source" "$DOTFILES_TARGET_HOME/$target" || status=1
  done < <(dotfiles_links "$1")
  return "$status"
}

config_git() {
  local status=0
  config_links git || status=1
  announce_missing_git_identity \
    "$DOTFILES_TARGET_HOME/.config/git/gitconfig-work"
  announce_missing_git_identity \
    "$DOTFILES_TARGET_HOME/.config/git/gitconfig-local"
  return "$status"
}

# Only the 1Password agent wiring is tracked. Hosts live in the untracked
# ~/.ssh/config.local, which the tracked file includes first.
config_ssh() {
  dotfiles_run mkdir -p "$DOTFILES_TARGET_HOME/.ssh"
  dotfiles_run chmod 700 "$DOTFILES_TARGET_HOME/.ssh"
  config_links ssh
}

# Every value the daemon sets is in effect, by the test doctor makes.
launch_daemon_in_effect() {
  local key value
  while IFS='=' read -r key value; do
    dotfiles_sysctl_reaches "$key" "$value" || return 1
  done < <(dotfiles_launch_daemon_sysctls "$1")
}

# Root-owned and outside every home, so this is the one step that goes through
# sudo. Nothing to do only when the copy is identical and its values are in
# effect: a copy whose load failed, or whose run left the values low, is loaded
# again rather than reported as installed (#52). `launchctl print` would not
# do: a job that ran once stays loaded whatever its run did. Nor is it needed
# beside the values: launchd loads every plist here at boot, so a copy whose
# load failed loads then. If launchd refuses the job at boot, a reload cannot
# load it either.
# Otherwise bootout first, as launchd keeps a loaded definition and would not
# run a changed one; loading runs it at once, so the values apply without a
# reboot.
install_launch_daemon() {
  local source label target
  source=$DOTFILES_ROOT/$1
  label=$(basename -- "$1" .plist)
  if [ -z "$DOTFILES_LAUNCH_DAEMONS_DIR" ]; then
    dotfiles_info "system-wide, skipped for this target home: $label"
    return 0
  fi
  target=$DOTFILES_LAUNCH_DAEMONS_DIR/$label.plist
  if cmp -s "$source" "$target" && launch_daemon_in_effect "$1"; then
    dotfiles_info "launch daemon already installed: $target"
    return 0
  fi
  dotfiles_run sudo install -m 644 -o root -g wheel "$source" "$target" || return 1
  dotfiles_run sudo launchctl bootout "system/$label" 2>/dev/null || :
  dotfiles_run sudo launchctl bootstrap system "$target"
}

config_wezterm() {
  local status=0
  config_links wezterm || status=1
  install_launch_daemon "$DOTFILES_SOCKET_BUFFERS_DAEMON" || status=1
  return "$status"
}

# Merged, never linked: the Settings window rewrites settings.json atomically,
# so a symlink would turn back into a plain file on the first change. agterm
# reads the file at launch, and restoreMode applies only from a new launch.
config_agterm() {
  local status=0
  config_links agterm || status=1
  dotfiles_merge_json agterm/settings.json \
    "$DOTFILES_TARGET_HOME/Library/Application Support/agterm/settings.json" \
    || status=1
  return "$status"
}

# Applied through `gh config set`, never symlinked: gh writes its own state
# into this file — it added `version: "1"` the first time the link was in
# place, dirtying the repository — so the file has to stay gh's own.
# GH_CONFIG_DIR aims gh at the target home like everything else this unit writes.
config_gh() {
  local key value status=0
  if [ "${DRY_RUN:-0}" != 1 ] && ! command -v gh >/dev/null 2>&1; then
    dotfiles_warn 'gh is unavailable; skipping its preferences'
    return 0
  fi
  while IFS=': ' read -r key value; do
    [ -n "$key" ] || continue
    case "$key" in '#'*) continue ;; esac
    dotfiles_run env GH_CONFIG_DIR="$DOTFILES_TARGET_HOME/.config/gh" \
      gh config set "$key" "$value" || status=1
  done < "$DOTFILES_ROOT/gh/config.yml"
  return "$status"
}

# Merged, never copied: `docker login` writes registry credentials into the
# same file, and replacing it would log the user out of every registry.
config_docker() {
  dotfiles_merge_json docker/config.json \
    "$DOTFILES_TARGET_HOME/.docker/config.json"
}

config_claude() {
  local item item_name status=0
  config_links claude || status=1
  for item in "$DOTFILES_ROOT"/claude/skills/*; do
    [ -d "$item" ] || continue
    item_name=$(basename -- "$item")
    dotfiles_link "claude/skills/$item_name" \
      "$DOTFILES_TARGET_HOME/.claude/skills/$item_name" || status=1
  done
  for item in "$DOTFILES_ROOT"/claude/hooks/*.sh; do
    [ -f "$item" ] || continue
    item_name=$(basename -- "$item")
    dotfiles_link "claude/hooks/$item_name" \
      "$DOTFILES_TARGET_HOME/.claude/hooks/$item_name" || status=1
  done
  dotfiles_prune_orphan_links "$DOTFILES_TARGET_HOME/.claude"
  dotfiles_prune_orphan_links "$DOTFILES_TARGET_HOME/.claude/skills"
  dotfiles_prune_orphan_links "$DOTFILES_TARGET_HOME/.claude/hooks"
  # The one step that stops the unit: the plugin CLI writes the same
  # settings.json, and must not touch a file the merge could not parse.
  install_claude_settings || return 1
  install_claude_plugin || status=1
  return "$status"
}

# A unit with a function runs it; anything else is defined entirely by its rows
# in setup/links.tsv. run_step suspends set -e, so a unit function tries every
# step, records each failure in its own status and returns it: a failed link
# must fail the unit without costing it the merge or the install after it.
install_config_unit() {
  local unit function_name
  unit=$1
  function_name=config_${unit//-/_}
  if declare -F "$function_name" >/dev/null; then
    "$function_name"
  else
    config_links "$unit"
  fi
}

install_config() {
  local requested unit matched
  requested=${1:-all}
  matched=0

  for unit in $CONFIG_UNITS; do
    case "$requested" in
      all|"$unit")
        run_step "config $unit" install_config_unit "$unit"
        matched=1
        ;;
    esac
  done

  if [ "$matched" -ne 1 ]; then
    dotfiles_die "unknown config unit: $requested (known: $CONFIG_UNITS)"
    return 1
  fi
}
