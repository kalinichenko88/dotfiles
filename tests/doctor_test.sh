#!/bin/bash

set -eu

# The helper path is resolved from this script at runtime.
# shellcheck disable=SC1091
. "$(dirname "$0")/test_helper.sh"
export DOTFILES_HOMEBREW_BIN="$TEST_ROOT/tests/fixtures/bin/brew"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-doctor.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
target_home=$tmp/home
apps_root=$tmp/apps-root
stub_bin=$tmp/bin
mkdir -p "$target_home/.nvm/versions/node/v24.18.0" \
  "$target_home/.nvm/alias" "$stub_bin" "$tmp/doctor-tmp"
export TMPDIR=$tmp/doctor-tmp/
printf 'v24.18.0\n' > "$target_home/.nvm/alias/default"

# Every cask with a row in the app table needs a real bundle, Homebrew's
# receipt or not: a failed upgrade leaves an empty directory behind (#68).
cask_apps=$(awk -F '\t' '!/^#/ && NF >= 2' "$TEST_ROOT"/setup/cask-apps*.tsv)
while IFS=$'\t' read -r _ bundle_path; do
  mkdir -p "$apps_root$bundle_path/Contents"
  : > "$apps_root$bundle_path/Contents/Info.plist"
done <<<"$cask_apps"
# A tracked row, so the tracked Brewfile declares its cask and the stub lists it.
IFS=$'\t' read -r listed_cask listed_bundle < <(awk -F '\t' \
  '!/^#/ && $1 != "obsidian" { print; exit }' "$TEST_ROOT/setup/cask-apps.tsv")

for command_name in opencode lms op codex; do
  ln -s /usr/bin/true "$stub_bin/$command_name"
done
# The real claude would clone the plugin from GitHub during bootstrap.
ln -s "$TEST_ROOT/tests/fixtures/bin/claude" "$stub_bin/claude"

PATH="$stub_bin:$PATH" DOTFILES_TARGET_HOME="$target_home" \
  "$TEST_ROOT/scripts/bootstrap.sh" config >/dev/null

# Bootstrap writes no work identity; the rest of the run needs a real one, so
# that the warning does not muddy the other assertions.
printf '[user]\n    email = person@example.test\n' \
  > "$target_home/.config/git/gitconfig-work"

# Doctor verifies the shared baseline plus the optional machine-local manifest,
# so the stub state has to cover both.
manifest() {
  cat "$TEST_ROOT/Brewfile"
  [ -f "$TEST_ROOT/Brewfile.local" ] && cat "$TEST_ROOT/Brewfile.local"
  return 0
}

brew_formulae=$(manifest | awk 'match($0, /^brew "[^"]+"/) {
  value=substr($0, RSTART + 6, RLENGTH - 7)
  sub(/^.*\//, "", value)
  print value
}')
brew_casks=$(manifest | awk 'match($0, /^cask "[^"]+"/) {
  value=substr($0, RSTART + 6, RLENGTH - 7)
  sub(/^.*\//, "", value)
  if (value != "obsidian") print value
}')
brew_taps=$(manifest | awk 'match($0, /^tap "[^"]+"/) {
  print substr($0, RSTART + 5, RLENGTH - 6)
}')

# gh preferences are read back through `gh config get`, so the stub answers
# from the same file bootstrap applies.
gh_preferences=$(sed -n 's/^\([a-z_]*\): \(.*\)$/\1=\2/p' "$TEST_ROOT/gh/config.yml")

# Recorded from the real `claude plugin list --json` with the plugin installed.
claude_plugins=$(cat "$TEST_ROOT/tests/fixtures/claude-plugin-list.json")

doctor_path="$TEST_ROOT/tests/fixtures/bin:$stub_bin:/usr/bin:/bin"

# Every invocation shares the same stub environment; a caller overrides one
# piece of it by setting STUB_* in front of the call.
run_doctor() {
  BREW_STUB_FORMULAE="${STUB_FORMULAE-$brew_formulae}" \
  BREW_STUB_CASKS="${STUB_CASKS-$brew_casks}" \
  BREW_STUB_TAPS="${STUB_TAPS-$brew_taps}" \
  BREW_STUB_OUTDATED="${STUB_OUTDATED-}" \
  GH_STUB_CONFIG="${STUB_GH_CONFIG-$gh_preferences}" \
  GH_STUB_CONFIG_DIR="$target_home/.config/gh" \
  SYSCTL_STUB_VALUES="${STUB_SYSCTL-}" \
  CLAUDE_STUB_PLUGINS="${STUB_CLAUDE_PLUGINS-$claude_plugins}" \
  PATH="$doctor_path" DOTFILES_TARGET_HOME="$target_home" \
  DOTFILES_APPLICATIONS_ROOT="$apps_root" \
  "$TEST_ROOT/scripts/doctor.sh"
}

if run_doctor > "$tmp/empty-node.out"; then
  fail 'doctor must reject an empty expected Node directory'
fi
assert_file_contains "$tmp/empty-node.out" 'missing node v24.18.0'

mkdir -p "$target_home/.nvm/versions/node/v24.18.0/bin"
printf '#!/bin/sh\nprintf "v24.18.0\\n"\n' > \
  "$target_home/.nvm/versions/node/v24.18.0/bin/node"
chmod +x "$target_home/.nvm/versions/node/v24.18.0/bin/node"

# A probe that hangs must not hang doctor. This one succeeds in the end, so only
# the timeout makes it a missing login.
rm "$stub_bin/op"
printf '#!/bin/sh\nsleep 5\n' > "$stub_bin/op"
chmod +x "$stub_bin/op"
STUB_OUTDATED=fd DOCTOR_AUTH_TIMEOUT_SECONDS=1 run_doctor > "$tmp/ready.out" || \
  fail "doctor failed a ready machine: $(grep '^missing' "$tmp/ready.out")"
ln -sf /usr/bin/true "$stub_bin/op"
assert_file_contains "$tmp/ready.out" 'needs-login auth 1Password CLI'
assert_file_contains "$tmp/ready.out" 'needs-login auth npm'
# The gh preferences are read from the target home, where bootstrap wrote them.
assert_file_contains "$tmp/ready.out" 'present config gh-git_protocol'
# System-wide state is not checked for a home other than the user's own.
assert_file_excludes "$tmp/ready.out" 'unix-socket-buffers'

assert_file_contains "$tmp/ready.out" 'present-manual cask obsidian'
grep -Fx "present cask $listed_cask" "$tmp/ready.out" >/dev/null ||
  fail "a cask Homebrew lists must read as present: $listed_cask"
assert_file_excludes "$tmp/ready.out" 'missing manual-command'
assert_file_contains "$tmp/ready.out" 'warning outdated fd'
assert_file_contains "$tmp/ready.out" 'needs-login auth GitHub CLI'
assert_file_excludes "$tmp/ready.out" 'AUTH_SECRET_SENTINEL'
assert_file_excludes "$tmp/ready.out" 'NPM_AUTH_SECRET_SENTINEL'

# A failed cask upgrade can leave Homebrew listing the cask over an empty
# bundle, and a bare directory is no hand-installed app either (#68).
for emptied in "$listed_cask:$listed_bundle" 'obsidian:/Applications/Obsidian.app'; do
  cask=${emptied%%:*}
  bundle=$apps_root${emptied#*:}
  mv "$bundle/Contents/Info.plist" "$tmp/Info.plist"
  if run_doctor > "$tmp/empty-bundle.out"; then
    fail "a bundle with no Info.plist must fail doctor for cask $cask"
  fi
  assert_file_contains "$tmp/empty-bundle.out" "missing cask $cask"
  mv "$tmp/Info.plist" "$bundle/Contents/Info.plist"
done

# A gh preference that drifted from the tracked file is a required failure.
if STUB_GH_CONFIG='git_protocol=https' run_doctor > "$tmp/gh-drift.out"; then
  fail 'a drifted gh preference must fail doctor'
fi
assert_file_contains "$tmp/gh-drift.out" 'missing config gh-git_protocol'

# A merged file holding a second value is one bootstrap refuses to merge into,
# so doctor must not call it present either.
agterm_settings="$target_home/Library/Application Support/agterm/settings.json"
cp "$agterm_settings" "$tmp/agterm-settings.json"
{ printf '{"theme":"x"}'; cat "$tmp/agterm-settings.json"; } > "$agterm_settings"
if run_doctor > "$tmp/agterm-two-values.out"; then
  fail 'a merged file with a second JSON value must fail doctor'
fi
assert_file_contains "$tmp/agterm-two-values.out" 'missing config agterm-settings'
cp "$tmp/agterm-settings.json" "$agterm_settings"

# A tracked string that drifted to a longer one is a value the next bootstrap
# rewrites, so it is missing in each merged file (#51). What other tools add
# around the tracked values is not drift.
while IFS='|' read -r label file drift addition; do
  merged=$target_home/$file
  cp "$merged" "$tmp/merged.json"
  jq "$drift" "$tmp/merged.json" > "$merged"
  if run_doctor > "$tmp/merged-drift.out"; then
    fail "a tracked string that grew longer must fail doctor: $label"
  fi
  assert_file_contains "$tmp/merged-drift.out" "missing config $label"
  jq "$addition" "$tmp/merged.json" > "$merged"
  run_doctor > "$tmp/merged-addition.out" || \
    fail "values other tools add must not fail doctor: $label"
  assert_file_contains "$tmp/merged-addition.out" "present config $label"
  cp "$tmp/merged.json" "$merged"
done <<'EOF'
docker|.docker/config.json|.currentContext += "-arm"|.auths = {} | .cliPluginsExtraDirs |= ["/other"] + .
agterm-settings|Library/Application Support/agterm/settings.json|.fontFamily += " Nerd Font"|.other = 1
claude-settings|.claude/settings.json|.hooks.PreToolUse[0].hooks[0].command += ".old"|.hooks.PreToolUse |= [{"matcher": "Edit", "hooks": []}] + .
EOF

# Installed is not enough: a disabled plugin injects no rules and loads no skills.
assert_file_contains "$tmp/ready.out" 'present config claude-plugin'
if STUB_CLAUDE_PLUGINS=$(jq '.[0].enabled = false' <<<"$claude_plugins") \
  run_doctor > "$tmp/claude-plugin-disabled.out"; then
  fail 'a disabled Claude plugin must fail doctor'
fi
assert_file_contains "$tmp/claude-plugin-disabled.out" 'missing config claude-plugin'

# The socket buffers WezTerm's mux needs (#44): the installed daemon and the
# values in effect are both required, since `sysctl -w` alone is lost at boot.
daemon=dev.kalinichenko.unix-socket-buffers
mkdir -p "$tmp/LaunchDaemons"
cp "$TEST_ROOT/launchd/$daemon.plist" "$tmp/LaunchDaemons/"
buffers='net.local.stream.sendspace=65536
net.local.stream.recvspace=65536'
DOTFILES_LAUNCH_DAEMONS_DIR="$tmp/LaunchDaemons" STUB_SYSCTL=$buffers \
  run_doctor > "$tmp/buffers.out" || \
  fail "doctor failed applied socket buffers: $(grep '^missing' "$tmp/buffers.out")"
assert_file_contains "$tmp/buffers.out" "present config $daemon"
assert_file_contains "$tmp/buffers.out" 'present sysctl net.local.stream.recvspace'
if DOTFILES_LAUNCH_DAEMONS_DIR="$tmp/LaunchDaemons" \
  STUB_SYSCTL=${buffers/recvspace=65536/recvspace=8192} \
  run_doctor > "$tmp/buffers-default.out"; then
  fail 'socket buffers at the macOS default must fail doctor'
fi
assert_file_contains "$tmp/buffers-default.out" \
  'missing sysctl net.local.stream.recvspace'
rm "$tmp/LaunchDaemons/$daemon.plist"
if DOTFILES_LAUNCH_DAEMONS_DIR="$tmp/LaunchDaemons" STUB_SYSCTL=$buffers \
  run_doctor > "$tmp/buffers-no-daemon.out"; then
  fail 'socket buffers without their launch daemon must fail doctor'
fi
assert_file_contains "$tmp/buffers-no-daemon.out" "missing config $daemon"

# An absent work identity is safe — useConfigOnly refuses the commit — but an
# unedited copy of the example is not: the placeholder satisfies it.
mv "$target_home/.config/git/gitconfig-work" "$tmp/work-identity"
run_doctor > "$tmp/no-work.out" || \
  fail 'an absent work identity must not fail doctor'
assert_file_contains "$tmp/no-work.out" 'warning config git-work-email'
cp "$TEST_ROOT/git/gitconfig-work.example" \
  "$target_home/.config/git/gitconfig-work"
if run_doctor > "$tmp/placeholder-work.out"; then
  fail 'an unedited work-email placeholder must fail doctor'
fi
assert_file_contains "$tmp/placeholder-work.out" 'missing config git-work-email'
mv "$tmp/work-identity" "$target_home/.config/git/gitconfig-work"

# An older bootstrap symlinked the work identity and the signing keys into this
# repository, which is public. Doctor has to fail on that, not accept it because
# -f happens to follow the link.
mv "$target_home/.config/git/gitconfig-work" "$tmp/work-identity"
ln -s "$TEST_ROOT/git/gitconfig-personal" \
  "$target_home/.config/git/gitconfig-work"
if run_doctor > "$tmp/work-in-repo.out"; then
  fail 'a work identity symlinked into the repository must fail doctor'
fi
assert_file_contains "$tmp/work-in-repo.out" \
  'missing config git-work-email-in-repository'
rm "$target_home/.config/git/gitconfig-work"
mv "$tmp/work-identity" "$target_home/.config/git/gitconfig-work"

# A CLI with its own installer is not present right after bootstrap, so its
# absence must stay a warning — otherwise a first run can never finish.
unlink "$stub_bin/lms"
run_doctor > "$tmp/uninstalled-cli.out" || \
  fail 'a not-yet-installed manual CLI must not fail doctor'
assert_file_contains "$tmp/uninstalled-cli.out" 'warning manual-command LM Studio CLI'
ln -s /usr/bin/true "$stub_bin/lms"

# Only the exact version on one terminated line counts: not another version, an
# extra line, a NUL byte or a missing newline.
for node_output in 'v24.17.0\n' 'v24.18.0\n\n' 'v24.18.0\000\n' 'v24.18.0'; do
  printf '#!/bin/sh\nprintf "%s"\n' "$node_output" > \
    "$target_home/.nvm/versions/node/v24.18.0/bin/node"
  if run_doctor > "$tmp/wrong-node.out"; then
    fail "doctor must reject the Node version output $node_output"
  fi
  assert_file_contains "$tmp/wrong-node.out" 'missing node v24.18.0'
done

printf '#!/bin/sh\nprintf "v24.18.0\\n"\n' > \
  "$target_home/.nvm/versions/node/v24.18.0/bin/node"

unlink "$stub_bin/opencode"
printf '#!/bin/sh\nexit 1\n' > "$stub_bin/opencode"
chmod +x "$stub_bin/opencode"
if run_doctor > "$tmp/probe.out"; then
  fail 'doctor must fail when a present manual command fails its probe'
fi
assert_file_contains "$tmp/probe.out" 'probe-failed manual-command OpenCode'
unlink "$stub_bin/opencode"
ln -s /usr/bin/true "$stub_bin/opencode"

# A formula, a cask, a tap and the Node default, each missing on its own line and
# each counted. The cask has no row in the app table, so only Homebrew's receipt
# tells of it.
printf 'v22.23.1\n' > "$target_home/.nvm/alias/default"
if STUB_FORMULAE=$(grep -vx gitleaks <<<"$brew_formulae") \
  STUB_CASKS=$(grep -vx font-jetbrains-mono <<<"$brew_casks") \
  STUB_TAPS=$(grep -vx stripe/stripe-cli <<<"$brew_taps") \
  run_doctor > "$tmp/missing.out"; then
  fail 'doctor must fail when required entries are missing'
fi
for entry in 'formula gitleaks' 'cask font-jetbrains-mono' \
  'tap stripe/stripe-cli' 'node-default v24.18.0'; do
  assert_file_contains "$tmp/missing.out" "missing $entry"
done
assert_file_contains "$tmp/missing.out" 'Doctor found 4 required issue(s).'
printf 'v24.18.0\n' > "$target_home/.nvm/alias/default"

# An unusable pin stops the run instead of comparing with an empty version.
mkdir -p "$tmp/pins-root/setup"
printf 'NVM_VERSION=v1\n' > "$tmp/pins-root/setup/tool-versions.env"
if DOTFILES_ROOT="$tmp/pins-root" run_doctor > "$tmp/pins.out" 2> "$tmp/pins.err"; then
  fail 'doctor must refuse an unusable pin'
fi
assert_file_contains "$tmp/pins.err" 'has no usable NODE_VERSION'
[ ! -s "$tmp/pins.out" ] || fail 'doctor went on after an unusable pin'

[ -z "$(find "$tmp/doctor-tmp" -mindepth 1 -print -quit)" ] || \
  fail 'doctor temporary directories were not removed'

pass 'doctor distinguishes required failures from warnings and manual state'
