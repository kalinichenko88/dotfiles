#!/bin/bash

set -eu

# The helper path is resolved from this script at runtime.
# shellcheck disable=SC1091
. "$(dirname "$0")/test_helper.sh"

assert_make_target() {
  target=$1
  expected=$2
  output=$(make -s -n -C "$TEST_ROOT" "$target") || fail "make target failed: $target"
  printf '%s\n' "$output" | grep -F -- "$expected" >/dev/null || \
    fail "$target does not delegate to $expected"
}

assert_make_target bootstrap './scripts/bootstrap.sh all'
assert_make_target bootstrap-brew './scripts/bootstrap.sh brew'
assert_make_target bootstrap-tools './scripts/bootstrap.sh tools'
assert_make_target config-install './scripts/bootstrap.sh config'
assert_make_target update './scripts/bootstrap.sh update'
assert_make_target doctor './scripts/doctor.sh'
assert_make_target inventory './scripts/inventory.sh compare'
assert_make_target cleanup './scripts/bootstrap.sh cleanup'
# The second machine's catch-up command has to refresh the checkout first, and
# the pull belongs here rather than inside a script bash is still reading.
assert_make_target update 'git pull --ff-only'

# Every unit installable on its own, and named after what it actually installs.
# The list comes from bootstrap.sh, so Make and the dispatcher cannot disagree.
for unit in $("$TEST_ROOT/scripts/bootstrap.sh" units); do
  assert_make_target "config-$unit" "./scripts/bootstrap.sh config $unit"
done

# preinstall runs before the repository exists locally, and the SSH key comes
# from 1Password, which the bootstrap installs: the clone has to be HTTPS.
[ -x "$TEST_ROOT/scripts/preinstall.sh" ] || fail 'preinstall.sh is not executable'
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-make.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$GIT_STUB_LOG"\n' > "$tmp/bin/git"
chmod +x "$tmp/bin/git"
GIT_STUB_LOG="$tmp/git.log" DOTFILES_DESTINATION="$tmp/clone/dotfiles" \
  PATH="$tmp/bin:$PATH" "$TEST_ROOT/scripts/preinstall.sh" > /dev/null
assert_equals \
  "clone https://github.com/kalinichenko88/dotfiles.git $tmp/clone/dotfiles" \
  "$(cat "$tmp/git.log")"
assert_file_contains "$TEST_ROOT/README.md" 'scripts/preinstall.sh | bash'

# A target nobody can discover is a target nobody calls. The list comes from the
# Makefile itself, so adding an entry point without its `##` comment fails here.
help_output=$(make -s -C "$TEST_ROOT" help) || fail 'make help failed'
for target in $(grep -oE '^[a-z][a-z-]*:' "$TEST_ROOT/Makefile" | tr -d ':'); do
  printf '%s\n' "$help_output" | grep -F -- "make $target " >/dev/null || \
    fail "make help does not list $target"
done
printf '%s\n' "$help_output" | grep -F -- 'config-<unit>' >/dev/null || \
  fail 'make help does not offer the per-unit targets'

for removed_target in brew-dump cleanup-candidates security-audit; do
  if make -s -n -C "$TEST_ROOT" "$removed_target" >/dev/null 2>&1; then
    fail "$removed_target must not be part of the Make interface"
  fi
done

pass 'Make exposes only safe workstation entry points'
