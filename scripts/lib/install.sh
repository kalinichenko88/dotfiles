#!/bin/bash

# The functions that write configuration to the machine. Only bootstrap.sh
# sources this file, after common.sh, which sets DRY_RUN and FORCE and defines
# the message functions used here.

dotfiles_print_command() {
  printf '+'
  while [ "$#" -gt 0 ]; do
    printf ' %q' "$1"
    shift
  done
  printf '\n'
}

dotfiles_run() {
  if [ "${DRY_RUN:-0}" = 1 ]; then
    dotfiles_print_command "$@"
    return 0
  fi

  "$@"
}

dotfiles_path_exists() {
  [ -e "$1" ] || [ -L "$1" ]
}

dotfiles_backup_target() {
  local target timestamp backup
  target=$1
  timestamp=$(date '+%Y%m%d-%H%M%S')
  backup=${target}.backup.${timestamp}

  if dotfiles_path_exists "$backup"; then
    backup=${backup}.$$
  fi
  if dotfiles_path_exists "$backup"; then
    dotfiles_die "backup path already exists: $backup"
    return 1
  fi

  dotfiles_info "backing up $target to $backup"
  dotfiles_run mv "$target" "$backup"
}

dotfiles_prepare_parent() {
  local parent
  parent=$(dirname -- "$1")
  if [ ! -d "$parent" ]; then
    dotfiles_run mkdir -p "$parent"
  fi
}

dotfiles_link() {
  local relative_source target source_path
  relative_source=$1
  target=$2
  source_path=$DOTFILES_ROOT/$relative_source

  if [ ! -e "$source_path" ] && [ ! -L "$source_path" ]; then
    dotfiles_die "link source does not exist: $source_path"
    return 1
  fi

  if [ -L "$target" ] && [ "$(readlink "$target")" = "$source_path" ]; then
    dotfiles_info "link already installed: $target"
    return 0
  fi

  if dotfiles_path_exists "$target"; then
    if [ "${FORCE:-0}" != 1 ]; then
      dotfiles_die "target exists; rerun with FORCE=1 to back it up: $target"
      return 1
    fi
    dotfiles_backup_target "$target" || return 1
  fi

  dotfiles_prepare_parent "$target"
  dotfiles_run ln -s "$source_path" "$target"
  dotfiles_info "linked $target"
}

# Removes symlinks in a directory that point into this repository but whose
# source is gone: renaming or deleting a tracked skill or hook otherwise leaves
# a dangling link behind, and nothing else ever prunes it. Links pointing
# anywhere else are the user's own and are left alone.
dotfiles_prune_orphan_links() {
  local dir=$1 item

  for item in "$dir"/*; do
    [ -L "$item" ] || continue
    [ -e "$item" ] && continue
    [[ $(readlink "$item") == "$DOTFILES_ROOT"/* ]] || continue
    dotfiles_run rm -f "$item"
    dotfiles_info "removed orphaned link: $item"
  done
}

# Merges tracked JSON into a target other tools also write to. Arrays gain the
# tracked entries instead of being replaced, as jq's `*` would, deleting another
# tool's hook (#37); an entry naming $HOME/.claude/hooks/ is this repository's
# and goes once the tracked file drops it from an array the file still declares.
# A missing or blank target, or one holding null, is {}; a target that is not
# one JSON value fails the merge and stays as it was, as does a target that
# exists but is not a regular file. No FORCE.
dotfiles_merge_json() {
  local relative_source target program source_path target_dir temp_file input
  relative_source=$1
  target=$2
  # $source and $s are jq variables, and $HOME is text jq matches, not a
  # shell expansion.
  # shellcheck disable=SC2016
  program='
    def merge($s):
      if type == "object" and ($s | type) == "object" then
        reduce ($s | keys_unsorted[]) as $k (.; .[$k] |= merge($s[$k]))
      elif type == "array" and ($s | type) == "array" then
        (. - ([.[] | select(tostring | contains("$HOME/.claude/hooks/"))] - $s)) as $kept
        | $kept + ($s - $kept)
      else $s end;
    if length > 1 then error("more than one JSON value") else .[0] // {} end
    | merge($source[0])'
  source_path=$DOTFILES_ROOT/$relative_source
  target_dir=$(dirname -- "$target")

  if [ ! -f "$source_path" ]; then
    dotfiles_die "merge source is not a file: $source_path"
    return 1
  fi
  # A directory, a dangling symlink or anything else that exists but is not a
  # regular file is a conflict, not a missing settings file: reading it as {}
  # would skip the backup, and the mv below would write inside a directory or
  # replace the link. dotfiles_link already treats these as a conflict.
  if dotfiles_path_exists "$target" && [ ! -f "$target" ]; then
    dotfiles_die "merge target is not a regular file, move it away by hand: $target"
    return 1
  fi
  if [ "${DRY_RUN:-0}" = 1 ]; then
    dotfiles_info "would merge $relative_source into $target"
    return 0
  fi

  mkdir -p "$target_dir"
  if ! temp_file=$(mktemp "$target_dir/.dotfiles-merge.XXXXXX"); then
    dotfiles_die "could not create a temporary file next to $target"
    return 1
  fi

  # Slurped, so jq parses the whole file: a missing or blank target is [] and
  # starts from {}, and a stray brace or a second value fails the merge.
  input=$target
  [ -f "$target" ] || input=/dev/null
  if ! jq -s --slurpfile source "$source_path" "$program" "$input" \
    > "$temp_file"; then
    rm -f "$temp_file"
    dotfiles_die "could not merge $relative_source into $target"
    return 1
  fi
  chmod 600 "$temp_file"

  # Values, not bytes: agterm and Docker write their own layout, and a merge
  # that changes nothing must not back up and rewrite on every run.
  if [ -f "$target" ] && jq -e --slurpfile merged "$temp_file" \
    '. == $merged[0]' "$target" >/dev/null 2>&1; then
    rm -f "$temp_file"
    dotfiles_info "merge already applied: $target"
    return 0
  fi
  if [ -f "$target" ] && ! dotfiles_backup_target "$target"; then
    rm -f "$temp_file"
    return 1
  fi

  mv "$temp_file" "$target"
  dotfiles_info "merged $relative_source into $target"
}
