#!/bin/bash

set -eu

# The helper path is resolved from this script at runtime.
# shellcheck disable=SC1091
. "$(dirname "$0")/test_helper.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-bootstrap.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/no-brew-bin"

DRY_RUN=1 DOTFILES_TARGET_HOME="$tmp/home" \
  "$TEST_ROOT/scripts/bootstrap.sh" tools > "$tmp/tools.out"

for value in \
  'v0.40.3' \
  'nvm install v24.18.0' \
  'nvm alias default v24.18.0'; do
  assert_file_contains "$tmp/tools.out" "$value"
done

[ ! -e "$tmp/home/.nvm" ] || fail 'tools dry run mutated the target home'

# A missing or unsafe pin stops the tools step before it runs anything. `all`
# needs one case of its own: run_step suspends errexit there.
mkdir -p "$tmp/pins-root/setup"
while read -r command pins; do
  printf '%b\n' "$pins" > "$tmp/pins-root/setup/tool-versions.env"
  if DRY_RUN=1 DOTFILES_ROOT="$tmp/pins-root" DOTFILES_TARGET_HOME="$tmp/home" \
    DOTFILES_HOMEBREW_BIN="$TEST_ROOT/tests/fixtures/bin/brew" \
    "$TEST_ROOT/scripts/bootstrap.sh" "$command" \
    > "$tmp/pins.out" 2> "$tmp/pins.err"; then
    fail "$command accepted unusable pins: $pins"
  fi
  assert_file_contains "$tmp/pins.err" 'tool-versions.env has no usable N'
  assert_file_excludes "$tmp/pins.out" 'nvm'
done <<'EOF'
tools NVM_VERSION=v1
tools NODE_VERSION=v1
tools NVM_VERSION=v1 id\nNODE_VERSION=v1
tools NVM_VERSION=v1\nNODE_VERSION=v1;id
all NVM_VERSION=v1\nNODE_VERSION=v1;id
EOF

DRY_RUN=1 DOTFILES_TARGET_HOME="$tmp/home" \
  "$TEST_ROOT/scripts/bootstrap.sh" all > "$tmp/all.out"
assert_file_contains "$tmp/all.out" 'scripts/doctor.sh'
assert_file_contains "$tmp/all.out" 'bootstrap-complete'
[ ! -e "$tmp/home/.config/dotfiles/bootstrap-complete" ] || \
  fail 'all dry run created the target completion marker'

if DOTFILES_HOMEBREW_BIN="$tmp/no-brew-bin/brew" \
  PATH="$tmp/no-brew-bin:/usr/bin:/bin" DOTFILES_TARGET_HOME="$tmp/home" \
  "$TEST_ROOT/scripts/bootstrap.sh" brew > "$tmp/brew.out" 2> "$tmp/brew.err"; then
  fail 'missing Homebrew must require explicit authorization'
fi
assert_file_contains "$tmp/brew.err" 'INSTALL_HOMEBREW=1'

DRY_RUN=1 INSTALL_HOMEBREW=1 \
  DOTFILES_HOMEBREW_BIN="$tmp/no-brew-bin/brew" \
  PATH="$tmp/no-brew-bin:/usr/bin:/bin" \
  DOTFILES_TARGET_HOME="$tmp/home" \
  "$TEST_ROOT/scripts/bootstrap.sh" brew > "$tmp/brew-dry.out"
assert_file_contains "$tmp/brew-dry.out" 'https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh'
assert_file_contains "$tmp/brew-dry.out" "$tmp/no-brew-bin/brew bundle install --file"

# Homebrew will not load a formula or cask from an untrusted third-party tap,
# and `brew bundle` aborts on the first one. Every tap the Brewfile declares
# has to be trusted before the bundle runs, or a new machine cannot finish.
while IFS= read -r tap; do
  [ -n "$tap" ] || continue
  assert_file_contains "$tmp/brew-dry.out" "trust --tap $tap"
done < <(sed -n -E 's/^tap "([^"]+)".*/\1/p' "$TEST_ROOT/Brewfile")

if DRY_RUN=1 DOTFILES_HOMEBREW_BIN="$TEST_ROOT/tests/fixtures/bin/brew" \
  BREW_STUB_PREFIX=/usr/local PATH="$TEST_ROOT/tests/fixtures/bin:/usr/bin:/bin" \
  DOTFILES_TARGET_HOME="$tmp/home" \
  "$TEST_ROOT/scripts/bootstrap.sh" brew > "$tmp/intel.out" 2> "$tmp/intel.err"; then
  fail 'bootstrap must reject an Intel Homebrew prefix on Apple Silicon'
fi
assert_file_contains "$tmp/intel.err" 'expected /opt/homebrew'

mkdir -p "$tmp/wrong-origin-home/.nvm"
git -C "$tmp/wrong-origin-home/.nvm" init -q
git -C "$tmp/wrong-origin-home/.nvm" remote add origin \
  https://example.invalid/not-nvm.git
if DRY_RUN=1 DOTFILES_TARGET_HOME="$tmp/wrong-origin-home" \
  "$TEST_ROOT/scripts/bootstrap.sh" tools \
  > "$tmp/origin.out" 2> "$tmp/origin.err"; then
  fail 'bootstrap must reject a checkout with an unexpected origin'
fi
assert_file_contains "$tmp/origin.err" 'unexpected origin'

# Cleanup uninstalls, so it reads the shared baseline and this machine's own
# manifest together — pointed at the tracked Brewfile alone it would remove
# everything Brewfile.local declares — and it does not pass --force unasked.
cleanup_env() {
  DRY_RUN=1 DOTFILES_HOMEBREW_BIN="$TEST_ROOT/tests/fixtures/bin/brew" \
    DOTFILES_TARGET_HOME="$tmp/home" "$@"
}

cleanup_env "$TEST_ROOT/scripts/bootstrap.sh" cleanup > "$tmp/cleanup.out"
assert_file_contains "$tmp/cleanup.out" 'bundle cleanup --file'
assert_file_excludes "$tmp/cleanup.out" '--force'

FORCE=1 cleanup_env "$TEST_ROOT/scripts/bootstrap.sh" cleanup \
  > "$tmp/cleanup-force.out"
assert_file_contains "$tmp/cleanup-force.out" 'bundle cleanup --force --file'

# Homebrew resets its trust store to what the manifest declares trusted, before
# it uninstalls anything. A tap missing here is refused until the next bootstrap.
mkdir -p "$tmp/trust-root"
cp "$TEST_ROOT/Brewfile" "$tmp/trust-root/Brewfile"
printf '%s\n' 'tap "local/declared"' 'brew "local/implied/tool"' \
  > "$tmp/trust-root/Brewfile.local"
for force in 0 1; do
  DOTFILES_ROOT="$tmp/trust-root" DRY_RUN=0 FORCE=$force \
    BREW_STUB_CLEANUP_MANIFEST="$tmp/cleanup-manifest" \
    DOTFILES_HOMEBREW_BIN="$TEST_ROOT/tests/fixtures/bin/brew" \
    DOTFILES_TARGET_HOME="$tmp/home" \
    "$TEST_ROOT/scripts/bootstrap.sh" cleanup > "$tmp/cleanup-trust.out"
  while IFS= read -r tap; do
    assert_file_contains "$tmp/cleanup-manifest" "tap \"$tap\", trusted: true"
  done < <(sed -n -E 's/^tap "([^"]+)".*/\1/p' "$TEST_ROOT/Brewfile"
    printf '%s\n' local/declared local/implied)
  # Without the packages next to the taps, Homebrew would uninstall them all.
  for package in 'brew "fd"' 'brew "local/implied/tool"'; do
    assert_file_contains "$tmp/cleanup-manifest" "$package"
  done
  assert_file_excludes "$tmp/cleanup-manifest" 'tap "fd"'
  rm "$tmp/cleanup-manifest"
done

# An empty manifest must stop the run, not uninstall the whole machine.
mkdir -p "$tmp/empty-root"
: > "$tmp/empty-root/Brewfile"
if DOTFILES_ROOT="$tmp/empty-root" cleanup_env \
  "$TEST_ROOT/scripts/bootstrap.sh" cleanup \
  > "$tmp/cleanup-empty.out" 2> "$tmp/cleanup-empty.err"; then
  fail 'cleanup must refuse an empty manifest'
fi
assert_file_contains "$tmp/cleanup-empty.err" 'declares nothing'

# run_step suspends errexit, so `all` and `update` see a failed command of the
# tools step only when the function returns non-zero itself. The `if` suspends
# errexit the same way.
tools_step() (
  export DOTFILES_TARGET_HOME=$1 FAIL_ON=$2 DRY_RUN=0
  # shellcheck disable=SC1091
  . "$TEST_ROOT/scripts/lib/common.sh"
  # shellcheck disable=SC1091
  . "$TEST_ROOT/scripts/lib/install.sh"
  # shellcheck disable=SC1091
  . "$TEST_ROOT/scripts/lib/runtimes.sh"
  stub() {
    printf '%s\n' "$*" >&2
    # A clone that fails still leaves nvm.sh, so only its status can fail the step.
    case "$*" in
      'git clone'*) cp -R "$tmp/nvm-home/.nvm" "$DOTFILES_TARGET_HOME/.nvm" ;;
    esac
    case "$*" in
      *'remote get-url'*) printf 'https://github.com/nvm-sh/nvm.git\n' ;;
      *"$FAIL_ON"*) return 3 ;;
    esac
  }
  git() { stub "git $*"; }
  print_manual_command_checks() { printf 'manual checklist\n'; }
  install_tools
)
mkdir -p "$tmp/nvm-home/.nvm/.git" "$tmp/new-home"
printf '%s\n' 'nvm() { stub "nvm $*"; }' > "$tmp/nvm-home/.nvm/nvm.sh"
if ! tools_step "$tmp/nvm-home" 'no such command' > "$tmp/step.out" 2>&1; then
  fail 'the tools step failed with no failed command'
fi
while IFS='|' read -r home command; do
  if tools_step "$tmp/$home" "$command" > "$tmp/step.out" 2>&1; then
    fail "the tools step hid a failed command: $command"
  fi
  assert_file_contains "$tmp/step.out" 'manual checklist'
  # Offline, the tag can be in the checkout already.
  [ "$command" != 'fetch --tags' ] || \
    assert_file_contains "$tmp/step.out" 'nvm alias default'
done <<'EOF'
new-home|git clone
nvm-home|fetch --tags
nvm-home|checkout --detach
nvm-home|nvm install
nvm-home|nvm alias default
EOF

pass 'bootstrap layers enforce pins, dry run, and the Homebrew boundary'
