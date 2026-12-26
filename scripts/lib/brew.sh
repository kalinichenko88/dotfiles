#!/bin/bash

# The Homebrew layer: the installer, the Brewfiles, their taps and cleanup. Only
# bootstrap.sh sources this file, after common.sh and install.sh. It also
# defines run_step, which this file calls.

install_homebrew() {
  local brew_command installer installer_url
  installer_url=https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
  brew_command=${DOTFILES_HOMEBREW_BIN:-/opt/homebrew/bin/brew}

  if [ -x "$brew_command" ]; then
    dotfiles_resolve_homebrew
    brew_command=$DOTFILES_BREW_COMMAND
  else
    if [ "${INSTALL_HOMEBREW:-0}" != 1 ]; then
      dotfiles_die 'Homebrew is missing; rerun with INSTALL_HOMEBREW=1 to authorize the official installer'
      return 1
    fi

    if [ "${DRY_RUN:-0}" = 1 ]; then
      dotfiles_print_command /bin/bash -c "\$(curl -fsSL $installer_url)"
    else
      if ! command -v curl >/dev/null 2>&1; then
        dotfiles_die 'curl is required to install Homebrew'
        return 1
      fi
      installer=$(curl -fsSL "$installer_url")
      /bin/bash -c "$installer"
    fi
  fi

  if [ "${DRY_RUN:-0}" != 1 ] && [ ! -x "$brew_command" ]; then
    dotfiles_die "Homebrew installer completed but $brew_command is unavailable"
    return 1
  fi
  if [ "${DRY_RUN:-0}" != 1 ]; then
    dotfiles_resolve_homebrew
    brew_command=$DOTFILES_BREW_COMMAND
    # The installer only writes shellenv into ~/.zprofile, which this process
    # never reads. Without this, the tools layer cannot see what brew installs.
    eval "$("$brew_command" shellenv)"
  fi

  install_brew_bundles "$brew_command"
}

# Taps arrive both as `tap "owner/name"` and inside a qualified `brew`/`cask`
# token.
brewfile_taps() {
  dotfiles_brewfile_records "$1" | awk -F '\t' '
    $1 == "tap" { print $2; next }
    $2 ~ /\// { sub(/\/[^\/]*$/, "", $2); print $2 }
  ' | sort -u
}

# Homebrew refuses to load a formula or cask from a third-party tap until that
# tap is trusted, and `brew bundle` aborts on the first one — which on a new
# machine is every tap here. Declaring a tap in a Brewfile is that decision, so
# apply it rather than making the user run `brew trust` and start over.
trust_brewfile_taps() {
  local brew_command brewfile tap
  brew_command=$1
  brewfile=$2

  while IFS= read -r tap; do
    [ -n "$tap" ] || continue
    dotfiles_run "$brew_command" trust --tap "$tap"
  done < <(brewfile_taps "$brewfile")
}

# Brewfile holds the shared baseline; the gitignored Brewfile.local holds
# software that belongs to this machine only.
install_brew_bundles() {
  local brew_command brewfile
  brew_command=$1

  # Recorded rather than fatal: `brew bundle` installs everything it can and
  # then reports what it could not, and one unadoptable application must not
  # cost the machine its shell and editor configuration.
  for brewfile in "$DOTFILES_ROOT/Brewfile" "$DOTFILES_ROOT/Brewfile.local"; do
    [ -f "$brewfile" ] || continue
    trust_brewfile_taps "$brew_command" "$brewfile"
    run_step "${brewfile##*/}" \
      dotfiles_run "$brew_command" bundle install --file "$brewfile"
  done
}

# `brew bundle cleanup` reads one Brewfile, and the shared baseline plus this
# machine's own manifest are two, so it gets both concatenated — pointing it at
# the tracked file alone would uninstall everything Brewfile.local declares.
#
# Never part of update: a package missing from a manifest is far more often an
# oversight than a decision. Without FORCE=1 Homebrew lists what it would remove
# and asks; FORCE=1 is what skips the question.
#
# Cleanup also resets Homebrew's trust store to the entries marked `trusted:`,
# before it uninstalls anything, so the taps bootstrap trusted are marked here.
cleanup_workstation() {
  local combined taps
  dotfiles_resolve_homebrew
  dotfiles_make_tmp dotfiles-cleanup
  combined=$DOTFILES_TMP/Brewfile
  dotfiles_manifest Brewfile Brewfile.local > "$combined"
  # A manifest that came out empty would uninstall the entire machine.
  if ! grep -qE '^(brew|cask) "' "$combined"; then
    dotfiles_die 'refusing to clean up: the combined manifest declares nothing'
    return 1
  fi
  taps=$(brewfile_taps "$combined" | sed 's/.*/tap "&", trusted: true/')
  printf '%s\n' "$taps" >> "$combined"

  if [ "${FORCE:-0}" = 1 ]; then
    dotfiles_run "$DOTFILES_BREW_COMMAND" bundle cleanup --force --file "$combined"
    return 0
  fi
  dotfiles_info 'rerun with FORCE=1 to skip the confirmation'
  dotfiles_run "$DOTFILES_BREW_COMMAND" bundle cleanup --file "$combined"
}
