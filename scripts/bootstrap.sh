#!/bin/bash

set -euo pipefail

unset CDPATH
SCRIPT_DIR=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# The library paths are derived from this script at runtime.
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/install.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/brew.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/runtimes.sh"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/config-units.sh"

trap dotfiles_cleanup_tmp EXIT

usage() {
  printf 'Usage: %s {all|brew|tools|config [unit]|update|cleanup|units}\n' "$0" >&2
}

# A first run trips on things bootstrap cannot fix for the machine: a cask
# whose application is already in /Applications and cannot be adopted, a file
# it refuses to overwrite without FORCE=1. Stopping at the first one leaves
# everything after it unprovisioned and makes the whole run start over, so a
# step records its failure, the run continues, and the list is reported at the
# end with a non-zero exit.
DOTFILES_FAILED_STEPS=

run_step() {
  local name status
  name=$1
  shift
  status=0
  "$@" || status=$?
  if [ "$status" -ne 0 ]; then
    DOTFILES_FAILED_STEPS="${DOTFILES_FAILED_STEPS:+$DOTFILES_FAILED_STEPS, }$name"
    dotfiles_warn "$name failed; continuing with the rest"
  fi
  return 0
}

report_failed_steps() {
  [ -n "$DOTFILES_FAILED_STEPS" ] || return 0
  dotfiles_die "finished with failures: $DOTFILES_FAILED_STEPS"
}

check_platform() {
  local system architecture
  system=$(uname -s)
  architecture=$(uname -m)

  if [ "$system" != Darwin ] || [ "$architecture" != arm64 ]; then
    dotfiles_die "this bootstrap supports Apple Silicon macOS only (found $system/$architecture)"
    return 1
  fi

  if ! xcode-select -p >/dev/null 2>&1; then
    dotfiles_die 'Command Line Tools are missing; run: xcode-select --install'
    return 1
  fi
}

# Guarded the same way `all` is, and for the same reason: this is the command a
# second machine runs to catch up, and an offline `brew update` must not cost it
# the configuration it was going to apply afterwards.
update_workstation() {
  dotfiles_resolve_homebrew
  run_step 'brew update' dotfiles_run "$DOTFILES_BREW_COMMAND" update
  install_brew_bundles "$DOTFILES_BREW_COMMAND"
  run_step 'brew upgrade' dotfiles_run "$DOTFILES_BREW_COMMAND" upgrade
  # Doctor checks the runtime and configuration manifests too, so update has to
  # apply everything it then verifies, or it reports drift it declined to fix.
  run_step 'user-space tools' install_tools
  install_config
  run_step verification dotfiles_run "$SCRIPT_DIR/doctor.sh"
}

print_manual_command_checks() {
  local kind name probe
  printf 'Manual command checks:\n'
  while IFS=$'\t' read -r kind name probe || [ -n "${kind:-}" ]; do
    case "$kind" in
      command) printf '  - %s: %s\n' "$name" "$probe" ;;
    esac
  done < <(dotfiles_manifest setup/manual-checks.tsv setup/manual-checks.local.tsv)
}

CONFIG_UNITS='dev-dirs git ssh zsh nvim wezterm agterm gh starship docker claude'

verify_target() {
  local marker
  marker=$DOTFILES_TARGET_HOME/.config/dotfiles/bootstrap-complete
  # Explicit, because run_step calls this with errexit suspended: a failing
  # doctor must not go on to write the marker that says it passed.
  dotfiles_run env \
    "DOTFILES_ROOT=$DOTFILES_ROOT" \
    "DOTFILES_TARGET_HOME=$DOTFILES_TARGET_HOME" \
    "$SCRIPT_DIR/doctor.sh" || return 1
  dotfiles_prepare_parent "$marker"
  dotfiles_run touch "$marker"
  dotfiles_info "target bootstrap verified: $marker"
}

main() {
  local command
  command=${1:-}

  # Answered before the platform check: the Makefile asks for this list on every
  # invocation, including `make help`, and must not depend on the host.
  if [ "$command" = units ]; then
    printf '%s\n' "$CONFIG_UNITS"
    return 0
  fi

  check_platform

  case "$command" in
    brew) install_homebrew ;;
    tools) install_tools ;;
    all)
      # Not guarded: without Homebrew at the expected prefix there is no run to
      # continue. Package failures inside it are recorded, the layer is not.
      install_homebrew
      run_step 'user-space tools' install_tools
      install_config
      run_step verification verify_target
      ;;
    config) install_config "${2:-all}" ;;
    update) update_workstation ;;
    cleanup) cleanup_workstation ;;
    *)
      usage
      return 1
      ;;
  esac

  report_failed_steps
}

main "$@"
