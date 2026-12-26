#!/bin/bash

# The NVM and Node layer. Only bootstrap.sh sources this file, after common.sh
# and install.sh. It also defines print_manual_command_checks, which this file
# calls.

# run_step calls these two with errexit suspended, so each command that can fail
# is checked explicitly. A failed source of nvm.sh leaves no nvm to install with.
install_node() {
  export NVM_DIR=$DOTFILES_TARGET_HOME/.nvm

  if [ "${DRY_RUN:-0}" = 1 ]; then
    dotfiles_print_command source "$NVM_DIR/nvm.sh"
  else
    # NVM is installed into the selected target home.
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh"
  fi

  dotfiles_run nvm install "$NODE_VERSION" || return 1
  dotfiles_run nvm alias default "$NODE_VERSION"
}

install_tools() {
  local nvm_dir nvm_url existing_origin status=0
  nvm_dir=$DOTFILES_TARGET_HOME/.nvm
  nvm_url=https://github.com/nvm-sh/nvm.git
  dotfiles_load_tool_versions || return 1

  if [ "${DRY_RUN:-0}" != 1 ] && ! command -v git >/dev/null 2>&1; then
    dotfiles_die 'git is required to install user-space tools; run the Brew layer first'
    return 1
  fi

  if [ -e "$nvm_dir" ] && [ ! -d "$nvm_dir/.git" ]; then
    dotfiles_die "NVM destination exists but is not a Git checkout: $nvm_dir"
    return 1
  fi
  if [ -d "$nvm_dir/.git" ]; then
    if ! existing_origin=$(git -C "$nvm_dir" remote get-url origin 2>/dev/null) || \
      [ "$existing_origin" != "$nvm_url" ]; then
      dotfiles_die 'NVM checkout has an unexpected origin'
      return 1
    fi
    dotfiles_run git -C "$nvm_dir" fetch --tags --force origin || status=1
  else
    dotfiles_run git clone "$nvm_url" "$nvm_dir" || status=1
  fi
  # After a failed fetch too: the pinned tag can be in the checkout already.
  { dotfiles_run git -C "$nvm_dir" checkout --detach "$NVM_VERSION" && \
    install_node; } || status=1
  print_manual_command_checks
  return "$status"
}
