#!/usr/bin/env bash
# Only skip builds for a nonempty diff covered by the always-on README checks.
set -euo pipefail

base="${1:-}"
head="${2:-HEAD}"
docs_only=false

# A missing base (e.g. a force push), an empty diff or any Git error runs full CI.
# Disable rename detection so moving source into docs still counts as a deletion.
if [[ "$base" =~ ^[0-9a-f]{40}$ ]] &&
   before="$(git rev-parse --verify --quiet "$base^{tree}")" &&
   after="$(git rev-parse --verify --quiet "$head^{tree}")" &&
   [[ "$before" != "$after" ]] &&
   git diff --quiet --no-renames --ignore-submodules=none "$before" "$after" -- . \
     ':(exclude,glob)*.md' \
     ':(exclude,glob)docs/**/*.md' \
     ':(exclude,glob)docs/assets/**/*.png' \
     ':(exclude)scripts/check-readme-links.py' \
     ':(exclude)scripts/check-readme-facts.py'; then
  docs_only=true
fi

echo "docs_only=$docs_only"
