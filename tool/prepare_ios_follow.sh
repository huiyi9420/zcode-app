#!/usr/bin/env bash
# Run only on a disposable clean checkout of the iOS default branch.
# This does not publish, push, install dependencies, or run upstream source.
set -euo pipefail

if [[ $# != 1 || -n "$(git status --porcelain)" ]]; then
  echo 'Usage on a clean disposable checkout: tool/prepare_ios_follow.sh vMAJOR.MINOR.PATCH' >&2
  exit 2
fi
tag=$1
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
base=$(git rev-parse HEAD)
read -r last_tag last_sha < tool/ios-android-baseline
[[ "$last_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$last_sha" =~ ^[0-9a-f]{40}$ ]] || exit 2
git fetch --no-tags https://github.com/by-yitong/zcode-app.git "refs/tags/$tag"
upstream_sha=$(git rev-parse FETCH_HEAD^{commit})
# Require a forward release on the same upstream lineage. Never trust the
# ordering of lexicographic tag names or accept a rewritten existing baseline.
git merge-base --is-ancestor "$last_sha" "$upstream_sha" || exit 3
if [[ "$tag" == "$last_tag" ]]; then
  [[ "$upstream_sha" == "$last_sha" ]] || exit 3
  echo "Already synced: $tag"
  exit 0
fi
if ! git diff --quiet "$last_sha" "$upstream_sha" -- ios tool/build_tipa.sh tool/prepare_ios_follow.sh tool/ios-android-baseline; then
  echo 'Upstream touched iOS build or sync files; review required.' >&2
  exit 3
fi

if ! git merge --no-ff --no-commit "$upstream_sha"; then
  test -f "$(git rev-parse --git-path MERGE_HEAD)" || exit 3
fi
# The iOS fork does not track the Android app or the Android-only overlay demo.
# Clear even upstream modify/delete conflicts under these deliberately excluded paths.
git rm -r -f --ignore-unmatch -- android third_party/flutter_overlay_window/example
# Never adopt upstream workflow or local forensic/build output changes.
for excluded in .github/workflows work third_party/flutter_overlay_window/android/.gradle; do
  if git diff --name-only --diff-filter=U -- "$excluded" | grep -q .; then
    # A real policy conflict is noteworthy; do not continue silently.
    echo "Protected path conflict: $excluded" >&2
    exit 3
  fi
  if ! git diff --cached --quiet "$base" -- "$excluded"; then
    git restore --source="$base" --staged --worktree -- "$excluded"
  fi
done
# Upstream changes its Android version at every tag. Retain iOS version,
# while allowing Git to merge changes to the rest of the pubspec separately.
if git ls-files -u -- pubspec.yaml | grep -q .; then
  td=$(mktemp -d)
  trap 'rm -rf "$td"' EXIT
  for stage in 1 2 3; do
    git show ":$stage:pubspec.yaml" | sed -E 's/^version:.*/version: __IOS_VERSION__/' > "$td/$stage"
  done
  git merge-file -p "$td/2" "$td/1" "$td/3" > "$td/merged" || {
    echo 'pubspec conflict beyond version; review required.' >&2
    exit 3
  }
  cp "$td/merged" pubspec.yaml
  git add pubspec.yaml
fi
if git ls-files -u | grep -q .; then
  git diff --name-only --diff-filter=U >&2
  exit 3
fi
old_version=$(git show "$base:pubspec.yaml" | awk '/^version:/ {print $2; exit}')
[[ "$old_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
prefix=${old_version%.*}
patch=${old_version##*.}
new_version="$prefix.$((10#$patch + 1))"
python3 - "$new_version" <<'PY'
from pathlib import Path
import re, sys
v = sys.argv[1]
p = Path("pubspec.yaml")
s, n = re.subn(r"^version:.*$", f"version: {v}", p.read_text(), flags=re.M)
if n != 1:
    raise SystemExit("Missing or duplicate pubspec version")
p.write_text(s)
pbx = Path("ios/Runner.xcodeproj/project.pbxproj")
s, n = re.subn(r"(MARKETING_VERSION|CURRENT_PROJECT_VERSION) = [0-9.]+;", r"\1 = " + v + ";", pbx.read_text())
if not n:
    raise SystemExit("Missing iOS build versions")
pbx.write_text(s)
PY
printf '%s %s\n' "$tag" "$upstream_sha" > tool/ios-android-baseline
git add pubspec.yaml ios/Runner.xcodeproj/project.pbxproj tool/ios-android-baseline
git diff --cached --check
git commit -m "同步 Android $tag 共享基线（iOS $new_version）"
printf 'Prepared %s from %s (%s)\n' "$new_version" "$tag" "$upstream_sha"
