#!/bin/zsh
# Remove generated build, package and cache outputs; the build scripts recreate them.
# Ignored local state such as .signing-identity, editor settings and worktrees is kept,
# which is why this is not `git clean -X`.
set -euo pipefail
cd "${0:A:h}/.."
rm -rf .build .build-e2e .build-e2e-unit build build-e2e dist .ruff_cache
find scripts -type d -name __pycache__ -prune -exec rm -rf {} +
