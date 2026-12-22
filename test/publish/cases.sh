#!/bin/sh
# Every case runs against a real daukle, and the one that composes a command
# provisions a real gh. A stub of either would be testing the stub.
#
# NOTHING HERE PUBLISHES, on any runner, ever. The composing case points at a
# repository that does not exist, with a token GitHub answers with 401, and
# asserts the first command from daukle's own --verbose trace. What follows a
# first look is in test/unit, against a GitHub made of Lua.
#
# A case carrying "needs-tools" provisions about 15 MB of gh and is skipped
# unless DAUKLE_PUBLISH_E2E=1, which CI sets on every runner.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
work="$root/test/publish/.work"

daukle=${DAUKLE:-}
if [ -z "$daukle" ]; then
  for candidate in \
    "$root/.daukle/build/daukle" \
    "$root/.daukle/build/daukle.exe" \
    "$root/.daukle/build/Release/daukle.exe" \
    "$root/.daukle/build/Debug/daukle.exe"
  do
    [ -x "$candidate" ] && daukle=$candidate && break
  done
fi
if [ -z "$daukle" ] || [ ! -x "$daukle" ]; then
  echo "no daukle binary: set DAUKLE, or check out daukle/daukle into .daukle and build it" >&2
  exit 1
fi

# The token every case reads. A publish that reached GitHub with this would be
# rejected; the cases that compose a command are pointed at a repository that
# does not exist, so it never gets that far.
DAUKLE_PUBLISH_PROBE_TOKEN=not-a-real-token
export DAUKLE_PUBLISH_PROBE_TOKEN

passed=0
failed=0
skipped=0

fail() {
  echo "FAIL $1: $2" >&2
  failed=$((failed + 1))
}

# As daukle spells them, for an expectation holding @OS@ or @ARCH@.
on_this_host() {
  case $(uname -s) in
    Linux) host_os=linux ;;
    Darwin) host_os=macos ;;
    *) host_os=windows ;;
  esac
  host_arch=$(uname -m)
  [ "$host_arch" = arm64 ] && host_arch=aarch64
  sed "s/@OS@/$host_os/g; s/@ARCH@/$host_arch/g"
}

run_case() {
  case_dir=$1
  name=$(basename "$case_dir")

  if [ -f "$case_dir/needs-tools" ] && [ "${DAUKLE_PUBLISH_E2E:-}" != "1" ]; then
    echo "skip $name: set DAUKLE_PUBLISH_E2E=1 to provision gh here" >&2
    skipped=$((skipped + 1))
    return
  fi

  sandbox="$work/$name"
  rm -rf "$sandbox"
  mkdir -p "$(dirname "$sandbox")"
  cp -R "$case_dir" "$sandbox"
  rm -f "$sandbox/expect-error.txt" "$sandbox/expect-output.txt" "$sandbox/needs-tools" \
        "$sandbox/task" "$sandbox/step"
  mkdir -p "$sandbox/plugins"
  cp "$root/plugin.lua" "$sandbox/plugins/plugin.lua"
  cp -R "$root/lib" "$sandbox/plugins/lib"

  DAUKLE_RELEASE_STEP=
  [ -f "$case_dir/step" ] && DAUKLE_RELEASE_STEP=$(cat "$case_dir/step")
  export DAUKLE_RELEASE_STEP

  command=publish
  [ -f "$case_dir/task" ] && command=$(cat "$case_dir/task")

  if [ -f "$case_dir/expect-error.txt" ]; then
    if (cd "$sandbox" && "$daukle" $command >stdout.txt 2>stderr.txt); then
      fail "$name" "expected a failure, got success"
      return
    fi
    # ONE clause per file, not several: this greps -F with the whole file as the
    # pattern, and grep reads several lines as alternatives, so a two-line file
    # would assert an OR while reading like an AND.
    clause=$(on_this_host < "$case_dir/expect-error.txt")
    if ! grep -qF "$clause" "$sandbox/stderr.txt" "$sandbox/stdout.txt"; then
      echo "--- stderr ---" >&2
      tail -20 "$sandbox/stderr.txt" >&2
      fail "$name" "message does not carry: $clause"
      return
    fi
    passed=$((passed + 1))
    return
  fi

  if ! (cd "$sandbox" && "$daukle" $command >stdout.txt 2>stderr.txt); then
    echo "--- stderr ---" >&2
    tail -20 "$sandbox/stderr.txt" >&2
    fail "$name" "$command failed"
    return
  fi

  # One literal per line the run's own output must carry, each asserted
  # separately, which is what makes this an AND where expect-error.txt is not.
  if [ -f "$case_dir/expect-output.txt" ]; then
    if ! grep -q . "$case_dir/expect-output.txt"; then
      fail "$name" "expect-output.txt is empty, so this case asserts nothing"
      return
    fi
    while IFS= read -r clause || [ -n "$clause" ]; do
      [ -n "$clause" ] || continue
      if ! grep -qF "$clause" "$sandbox/stdout.txt" "$sandbox/stderr.txt"; then
        echo "--- stderr ---" >&2
        tail -20 "$sandbox/stderr.txt" >&2
        fail "$name" "output does not carry: $clause"
        return
      fi
    done < "$case_dir/expect-output.txt"
  fi

  passed=$((passed + 1))
}

rm -rf "$work"
for case_dir in "$root"/test/publish/cases/*/; do
  [ -d "$case_dir" ] || continue
  run_case "${case_dir%/}"
done

# Pure Lua, run inside daukle through a staged plugin that requires the real
# lib/, because the sandbox is the only Lua these modules ever run in.
run_unit() {
  sandbox="$work/unit"
  mkdir -p "$sandbox/plugins/unit"
  cp "$root/test/unit/plugin.lua" "$sandbox/plugins/unit/plugin.lua"
  cp -R "$root/test/unit/tests" "$sandbox/plugins/unit/tests"
  cp -R "$root/lib" "$sandbox/plugins/unit/lib"
  printf 'schema = 1\nproject = "daukle/github-unit"\nversion = "1.0.0"\n\n[modules]\n\n[plugins]\nunit = "./plugins/unit"\n\n[toolchains.unit]\n' \
    > "$sandbox/daukle.toml"
  if (cd "$sandbox" && "$daukle" unit:test >stdout.txt 2>stderr.txt); then
    passed=$((passed + 1))
  else
    cat "$sandbox/stderr.txt" >&2
    fail unit "the message above lists what failed"
  fi
}

run_unit

echo "$passed passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
