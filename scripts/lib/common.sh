#!/bin/bash

set -u

unset CDPATH

if [ -z "${DOTFILES_ROOT:-}" ]; then
  DOTFILES_ROOT=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fi
DOTFILES_TARGET_HOME=${DOTFILES_TARGET_HOME:-$HOME}
DRY_RUN=${DRY_RUN:-0}
FORCE=${FORCE:-0}
export DOTFILES_ROOT DOTFILES_TARGET_HOME DRY_RUN FORCE

# The base prompt and the shared skills, published as a plugin so colleagues
# install them without these dotfiles. bootstrap installs it, doctor checks it.
# The repository is now kalinichenko88/craft-skills, and GitHub redirects the
# old name. Keep the old name: `marketplace add` records its source in
# settings.json and refuses another source for the same marketplace, so the
# new name fails on every machine that already has it.
DOTFILES_CLAUDE_MARKETPLACE=kalinichenko88/agent-skills
DOTFILES_CLAUDE_PLUGIN=craft@kalinichenko
export DOTFILES_CLAUDE_MARKETPLACE DOTFILES_CLAUDE_PLUGIN

# The socket buffers WezTerm's mux needs (#44). A LaunchDaemon is system-wide,
# so only a run for the user's own home touches /Library/LaunchDaemons: any
# other target home, tests included, gets an empty directory and skips it.
DOTFILES_SOCKET_BUFFERS_DAEMON=launchd/dev.kalinichenko.unix-socket-buffers.plist
if [ -z "${DOTFILES_LAUNCH_DAEMONS_DIR+set}" ]; then
  if [ "$DOTFILES_TARGET_HOME" = "$HOME" ]; then
    DOTFILES_LAUNCH_DAEMONS_DIR=/Library/LaunchDaemons
  else
    DOTFILES_LAUNCH_DAEMONS_DIR=
  fi
fi
export DOTFILES_SOCKET_BUFFERS_DAEMON DOTFILES_LAUNCH_DAEMONS_DIR

# The name=value pairs a tracked launch daemon passes to `sysctl -w`.
dotfiles_launch_daemon_sysctls() {
  sed -n 's|.*<string>\([a-z.]*=[0-9]*\)</string>.*|\1|p' "$DOTFILES_ROOT/$1"
}

# A value only has to reach the tracked one: a larger buffer set by hand does
# no harm. bootstrap and doctor share it, so "in effect" means one thing.
dotfiles_sysctl_reaches() {
  local actual
  actual=$(sysctl -n "$1" 2>/dev/null || :)
  case "$actual" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$actual" -ge "$2" ]
}

dotfiles_info() {
  printf 'info: %s\n' "$*"
}

dotfiles_warn() {
  printf 'warning: %s\n' "$*" >&2
}

dotfiles_die() {
  printf 'error: %s\n' "$*" >&2
  return 1
}

# Sets NVM_VERSION and NODE_VERSION from the tracked pins. The character class
# is the validation: an unsafe or malformed value simply does not match,
# leaving the variable empty.
dotfiles_load_tool_versions() {
  local pins=$DOTFILES_ROOT/setup/tool-versions.env name
  NVM_VERSION=$(sed -n 's/^NVM_VERSION=\([A-Za-z0-9._-]*\)$/\1/p' "$pins")
  NODE_VERSION=$(sed -n 's/^NODE_VERSION=\([A-Za-z0-9._-]*\)$/\1/p' "$pins")
  export NVM_VERSION NODE_VERSION
  for name in NVM_VERSION NODE_VERSION; do
    if [ -z "${!name}" ]; then
      dotfiles_die "setup/tool-versions.env has no usable $name"
      return 1
    fi
  done
}

# Private scratch directory plus its cleanup. An unset DOTFILES_TMP makes the
# removal a no-op on its own, so the trap needs no further guarding.
dotfiles_make_tmp() {
  local base
  base=${TMPDIR:-/tmp}
  DOTFILES_TMP=$(mktemp -d "${base%/}/$1.XXXXXX") || return 1
}

dotfiles_cleanup_tmp() {
  [ -n "${DOTFILES_TMP:-}" ] && /bin/rm -rf "$DOTFILES_TMP"
  DOTFILES_TMP=
}

# Streams a tracked manifest followed by its optional gitignored machine-local
# sibling, so machine-specific software never lands in the shared baseline.
# awk rather than cat: it terminates the last line of each file, so a tracked
# manifest that lost its trailing newline cannot glue its final entry onto the
# local file's first one and drop both.
dotfiles_manifest() {
  if [ -f "$DOTFILES_ROOT/$2" ]; then
    awk 1 "$DOTFILES_ROOT/$1" "$DOTFILES_ROOT/$2"
  else
    awk 1 "$DOTFILES_ROOT/$1"
  fi
}

# Streams `label<TAB>source<TAB>target` for the symlinked configuration, for one
# unit or, with no argument, all of them. bootstrap installs from this table and
# doctor verifies from it, so the two can no longer drift apart.
dotfiles_links() {
  awk -F '\t' -v unit="${1:-}" '
    NF && $1 !~ /^#/ && (unit == "" || $1 == unit) { print $2 "\t" $3 "\t" $4 }
  ' "$DOTFILES_ROOT/setup/links.tsv"
}

# Emits `kind<TAB>token` for every tap/brew/cask record on stdin or in the named
# files. Trusting taps, doctor and inventory each want something different out
# of a Brewfile, but all three were parsing it themselves; only the parse is
# shared here.
dotfiles_brewfile_records() {
  awk '
    match($0, /^(tap|brew|cask)[[:space:]]+"[^"]+"/) {
      record = substr($0, RSTART, RLENGTH)
      kind = record
      sub(/[[:space:]].*$/, "", kind)
      split(record, parts, "\"")
      print kind "\t" parts[2]
    }
  ' "$@"
}

# macOS ships no timeout(1). Callers only care whether the probe succeeded, so
# a killed command reporting failure is all the resolution needed.
dotfiles_run_with_timeout() {
  local timeout_seconds command_pid timer_pid command_status
  timeout_seconds=$1
  shift

  "$@" &
  command_pid=$!
  (sleep "$timeout_seconds"; kill -KILL "$command_pid" 2>/dev/null) \
    </dev/null >/dev/null 2>&1 &
  timer_pid=$!

  wait "$command_pid" && command_status=0 || command_status=$?
  kill "$timer_pid" 2>/dev/null || :
  wait "$timer_pid" 2>/dev/null || :
  return "$command_status"
}

dotfiles_resolve_homebrew() {
  local brew_command expected_prefix actual_prefix
  brew_command=${DOTFILES_HOMEBREW_BIN:-/opt/homebrew/bin/brew}
  expected_prefix=${DOTFILES_HOMEBREW_PREFIX:-/opt/homebrew}

  if [ ! -x "$brew_command" ]; then
    dotfiles_die "Apple Silicon Homebrew is unavailable at $brew_command"
    return 1
  fi
  if ! actual_prefix=$("$brew_command" --prefix 2>/dev/null); then
    dotfiles_die 'could not determine the Homebrew prefix'
    return 1
  fi
  if [ "$actual_prefix" != "$expected_prefix" ]; then
    dotfiles_die "Homebrew prefix is $actual_prefix; expected $expected_prefix on Apple Silicon"
    return 1
  fi
  DOTFILES_BREW_COMMAND=$brew_command
  export DOTFILES_BREW_COMMAND
}
