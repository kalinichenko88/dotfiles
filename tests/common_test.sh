#!/bin/bash

set -eu

# The helper path is resolved from this script at runtime.
# shellcheck disable=SC1091
. "$(dirname "$0")/test_helper.sh"

# shellcheck disable=SC1091
. "$TEST_ROOT/scripts/lib/common.sh"
# shellcheck disable=SC1091
. "$TEST_ROOT/scripts/lib/install.sh"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-common.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/repo/zsh" "$tmp/repo/docker" "$tmp/home"
printf 'source\n' > "$tmp/repo/zsh/zshrc"
printf '{"context":"colima"}\n' > "$tmp/repo/docker/config.json"

# Exported because the sourced library reads them, and because shellcheck 0.11
# calls a bare assignment unused — the CI image ships an older build that does
# not, so the lint gate was stricter locally than in CI.
export DOTFILES_ROOT=$tmp/repo
export DOTFILES_TARGET_HOME=$tmp/home

dotfiles_link zsh/zshrc "$tmp/home/.zshrc"
assert_equals "$tmp/repo/zsh/zshrc" "$(readlink "$tmp/home/.zshrc")"

target=caller-target
relative_source=caller-source
source_path=caller-path
dotfiles_link zsh/zshrc "$tmp/home/.zshrc"
assert_equals 'caller-target' "$target"
assert_equals 'caller-source' "$relative_source"
assert_equals 'caller-path' "$source_path"

rm "$tmp/home/.zshrc"
printf 'local\n' > "$tmp/home/.zshrc"
if dotfiles_link zsh/zshrc "$tmp/home/.zshrc"; then
  fail 'a conflicting file must fail without FORCE=1'
fi
assert_equals 'local' "$(cat "$tmp/home/.zshrc")"

FORCE=1 dotfiles_link zsh/zshrc "$tmp/home/.zshrc"
[ -L "$tmp/home/.zshrc" ] || fail 'forced link was not installed'
backup=$(find "$tmp/home" -maxdepth 1 -name '.zshrc.backup.*' -print | head -n 1)
[ -n "$backup" ] || fail 'forced link backup is missing'
assert_equals 'local' "$(cat "$backup")"

# agterm writes settings.json in its own layout, `"key" : value`. A merge that
# changes no value is no change: no backup, no rewrite.
mkdir -p "$tmp/repo/agterm" "$tmp/home/agterm"
jq . "$TEST_ROOT/tests/fixtures/agterm-settings.json" > "$tmp/repo/agterm/settings.json"
cp "$TEST_ROOT/tests/fixtures/agterm-settings.json" "$tmp/home/agterm/settings.json"
dotfiles_merge_json agterm/settings.json "$tmp/home/agterm/settings.json" >/dev/null
[ -z "$(find "$tmp/home/agterm" -name '*.backup.*' -print -quit)" ] || \
  fail 'a merge that changed no value made a backup'
cmp -s "$TEST_ROOT/tests/fixtures/agterm-settings.json" "$tmp/home/agterm/settings.json" || \
  fail 'a merge that changed no value rewrote the file'

# An empty or blank file holds no settings, the same as a missing one.
blank_count=0
for blank in '' '\n' ' \n\n'; do
  blank_count=$((blank_count + 1))
  blank_file=$tmp/home/agterm/blank-$blank_count.json
  printf '%b' "$blank" > "$blank_file"
  dotfiles_merge_json agterm/settings.json "$blank_file" >/dev/null
  jq -e --slurpfile source "$tmp/repo/agterm/settings.json" 'contains($source[0])' \
    "$blank_file" >/dev/null || \
    fail "a merge into a blank file was lost: $(printf %q "$blank")"
done

# A stray brace from a hand edit, or a second value, is not a file to merge
# into: the merge fails and leaves it as it was.
for broken in '{"theme":"x"}\n}\n' '{"theme":"x"}{"font":"y"}'; do
  printf '%b' "$broken" > "$tmp/home/agterm/broken.json"
  if dotfiles_merge_json agterm/settings.json "$tmp/home/agterm/broken.json" \
    >/dev/null 2>&1; then
    fail "a merge accepted a broken file: $(printf %q "$broken")"
  fi
  assert_equals "$(printf '%b' "$broken")" "$(cat "$tmp/home/agterm/broken.json")"
done

ln -s "$tmp/missing" "$tmp/home/.broken"
if dotfiles_link zsh/zshrc "$tmp/home/.broken"; then
  fail 'a broken symlink must be treated as a conflict'
fi
[ -L "$tmp/home/.broken" ] || fail 'broken symlink was changed without force'

# A merge target that exists but is not a regular file is the same conflict,
# not a missing settings file: the merge must not write inside a directory or
# replace a dangling symlink, and must leave both as they were.
mkdir -p "$tmp/home/merge-dir"
if dotfiles_merge_json agterm/settings.json "$tmp/home/merge-dir" >/dev/null 2>&1; then
  fail 'a merge accepted a directory as its target'
fi
[ -d "$tmp/home/merge-dir" ] || fail 'a merge replaced a directory target'
[ -z "$(find "$tmp/home/merge-dir" -mindepth 1 -print -quit)" ] || \
  fail 'a merge wrote inside a directory target'

ln -s "$tmp/nowhere.json" "$tmp/home/merge-link.json"
if dotfiles_merge_json agterm/settings.json "$tmp/home/merge-link.json" >/dev/null 2>&1; then
  fail 'a merge accepted a dangling symlink as its target'
fi
[ -L "$tmp/home/merge-link.json" ] || fail 'a merge replaced a dangling symlink'
assert_equals "$tmp/nowhere.json" "$(readlink "$tmp/home/merge-link.json")"
# The refusal comes before the temporary file and before the dry run returns.
[ -z "$(find "$tmp/home" -maxdepth 1 -name '.dotfiles-merge.*' -print -quit)" ] || \
  fail 'a refused merge left its temporary file behind'
if DRY_RUN=1 dotfiles_merge_json agterm/settings.json "$tmp/home/merge-dir" >/dev/null 2>&1; then
  fail 'a dry run accepted a directory as a merge target'
fi

# macOS ships no timeout(1), so this is hand-rolled; a broken version would hang
# doctor on the first auth probe that never returns. Measured on its own rather
# than across a whole doctor run, which made the old assertion flaky.
started_at=$SECONDS
if dotfiles_run_with_timeout 1 sleep 30; then
  fail 'a command killed by the timeout must report failure'
fi
elapsed=$((SECONDS - started_at))
[ "$elapsed" -lt 15 ] || fail "the 1s timeout took ${elapsed}s"
dotfiles_run_with_timeout 5 true || fail 'a command inside the budget must succeed'

DRY_RUN=1 dotfiles_link zsh/zshrc "$tmp/home/dry/.zshrc" >/dev/null
[ ! -e "$tmp/home/dry/.zshrc" ] || fail 'dry run mutated the target home'

printf 'cask "shared"\n' > "$tmp/repo/Brewfile"
assert_equals 'cask "shared"' "$(dotfiles_manifest Brewfile Brewfile.local | grep .)"
printf 'cask "machine-only"\n' > "$tmp/repo/Brewfile.local"
assert_equals 'cask "shared"
cask "machine-only"' "$(dotfiles_manifest Brewfile Brewfile.local | grep .)"

# A tracked manifest without a trailing newline must not swallow its own last
# entry and the local file's first one.
printf 'cask "shared"' > "$tmp/repo/Brewfile"
assert_equals 'cask "shared"
cask "machine-only"' "$(dotfiles_manifest Brewfile Brewfile.local | grep .)"

# A git hook and `git rebase --exec` export GIT_DIR. A test that inherited it
# would run its own `git init` and `git config` on the real repository.
git init -q "$tmp/caller-repo"
GIT_DIR="$tmp/caller-repo/.git" /bin/bash -c \
  '. "$1/tests/test_helper.sh"; git init -q "$2"; git -C "$2" config test.leak yes' \
  "$TEST_ROOT/tests/common_test.sh" "$TEST_ROOT" "$tmp/test-repo"
if git -C "$tmp/caller-repo" config test.leak >/dev/null; then
  fail 'a test wrote to the repository that GIT_DIR of its caller names'
fi
[ -d "$tmp/test-repo/.git" ] || fail 'a test with GIT_DIR set made no repository'

pass 'shared bootstrap primitives are safe and idempotent'
