#!/usr/bin/env bash
# Exercise real Git pathspecs without modifying the checkout or creating commits.
set -euo pipefail
scope="$(cd "$(dirname "$0")" && pwd)/ci-scope.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q

expect_scope() {
  local expected="$1" base="$2" actual
  git add -A
  actual="$("$scope" "$base" "$(git write-tree)")"
  if [[ "$actual" != "docs_only=$expected" ]]; then
    echo "Expected docs_only=$expected for $3, got $actual" >&2
    exit 1
  fi
}

mkdir -p docs/assets/examples scripts packages/sdk-ios .github/workflows
echo 'import Foundation' > packages/sdk-ios/Client.swift
git add -A
initial="$(git write-tree)"
expect_scope false "$initial" "an empty diff"
touch README.zh-CN.md docs/guide.md docs/assets/examples/screen.png \
      scripts/check-readme-links.py scripts/check-readme-facts.py
expect_scope true "$initial" "onboarding docs, images and their checkers"
expect_scope false "" "no base"
expect_scope false "0000000000000000000000000000000000000000" "a missing base"

for file in .github/workflows/ci.yml packages/sdk-ios/README.md docs/build.sh scripts/ci-scope.sh; do
  touch "$file"
  expect_scope false "$initial" "docs mixed with $file"
  rm "$file"
done
mv packages/sdk-ios/Client.swift docs/example.md
expect_scope false "$initial" "source renamed into docs"
echo "CI scope tests passed."
