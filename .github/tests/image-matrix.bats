#!/usr/bin/env -S bats # -*- mode: sh -*-
#
# Copyright (C) 2026 Red Hat, Inc.
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
# http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# SPDX-License-Identifier: Apache-2.0

setup() {
  bats_require_minimum_version 1.5.0
  matrix="$BATS_TEST_DIRNAME/../scripts/image-matrix.sh"
  cd "$BATS_TEST_TMPDIR"
  export LC_ALL=C
  export LIBC_VARIANTS='glibc musl'
  export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
  : > "$GITHUB_OUTPUT"
}

read_images() {
  local result
  result=$(< "$GITHUB_OUTPUT")
  [[ $result == images=* ]] || return 1
  jq "$@" <<< "${result#images=}"
}

prepare_selection() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
  git init -q --template=
  git config user.name 'Bats Fixture'
  git config user.email 'bats@example.test'
  git commit -qm 'Initialize fixture' --allow-empty
  export BASE_SHA
  BASE_SHA=$(git rev-parse HEAD)
  export HEAD_SHA="$BASE_SHA" CHANGED_ONLY=true EVENT_NAME=push
  export IMAGES_JSON='[{"suffix":"claude"},{"suffix":"codex"},{"suffix":"git"}]'
}

commit_paths() {
  local path
  for path; do
    mkdir -p "$(dirname "$path")"
    touch "$path"
  done
  git add -- "$@"
  git commit -qm 'Change fixture paths'
  HEAD_SHA=$(git rev-parse HEAD)
}

@test "discover reports plain and libc-specific Containerfiles" {
  mkdir -p addons/agents/{claude,codex} addons/devtools/{git,skipped}
  touch addons/agents/claude/Containerfile.{glibc,musl} \
    addons/agents/codex/Containerfile.glibc addons/devtools/git/Containerfile \
    addons/devtools/skipped/Containerfile.unsupported

  LIBC_VARIANTS='musl glibc' run -0 bash "$matrix" discover

  jq -S . > "$BATS_TEST_TMPDIR/expected.json" <<'EOF'
[
  {
    "suffix": "claude",
    "context": ".",
    "directory": "addons/agents/claude",
    "variants": [
      {"libc": "musl", "containerfile": "addons/agents/claude/Containerfile.musl"},
      {"libc": "glibc", "containerfile": "addons/agents/claude/Containerfile.glibc"}
    ]
  },
  {
    "suffix": "codex",
    "context": ".",
    "directory": "addons/agents/codex",
    "variants": [
      {"libc": "glibc", "containerfile": "addons/agents/codex/Containerfile.glibc"}
    ]
  },
  {
    "suffix": "git",
    "context": ".",
    "directory": "addons/devtools/git",
    "variants": [{"containerfile": "addons/devtools/git/Containerfile"}]
  }
]
EOF
  read_images -S . | diff -u "$BATS_TEST_TMPDIR/expected.json" -
}

@test "discover rejects a plain Containerfile alongside a libc variant" {
  mkdir -p addons/agents/claude
  touch addons/agents/claude/Containerfile{,.musl}

  run -1 bash "$matrix" discover

  [[ $output == *'addons/agents/claude mixes a plain Containerfile with libc variants'* ]]
  [[ ! -s $GITHUB_OUTPUT ]]
}

@test "discover rejects duplicate addon names across categories" {
  mkdir -p addons/{agents,devtools}/cli
  touch addons/{agents,devtools}/cli/Containerfile

  run -1 bash "$matrix" discover

  [[ $output == *'Duplicate addon name cli'* ]]
  [[ ! -s $GITHUB_OUTPUT ]]
}

@test "discover fails when there are no supported Containerfiles" {
  mkdir -p addons/devtools/skipped
  touch addons/devtools/skipped/Containerfile.unsupported

  run -1 bash "$matrix" discover

  [[ $output == *'No supported image Containerfiles found'* ]]
  [[ ! -s $GITHUB_OUTPUT ]]
}

@test "select uses the merge base for pull requests and both endpoints for pushes" {
  local pull_head
  prepare_selection
  commit_paths addons/agents/codex/test.sh
  pull_head=$HEAD_SHA
  git checkout -q --detach "$BASE_SHA"
  commit_paths addons/devtools/git/test.sh
  BASE_SHA=$HEAD_SHA
  HEAD_SHA=$pull_head

  EVENT_NAME=pull_request run -0 bash "$matrix" select
  [[ $(read_images -c 'map(.suffix)') == '["codex"]' ]]

  : > "$GITHUB_OUTPUT"
  run -0 bash "$matrix" select
  [[ $(read_images -c 'map(.suffix)') == '["codex","git"]' ]]
}

@test "select maps shared installer changes to Claude and Codex" {
  prepare_selection
  commit_paths scripts/build-acp.sh

  run -0 bash "$matrix" select

  [[ $(read_images -c 'map(.suffix)') == '["claude","codex"]' ]]
}

@test "select treats a change to the matrix script as a shared change" {
  prepare_selection
  commit_paths .github/scripts/image-matrix.sh

  run -0 bash "$matrix" select

  [[ $(< "$GITHUB_OUTPUT") == "images=$IMAGES_JSON" ]]
}

@test "select treats a change to the image catalog as a shared change" {
  prepare_selection
  commit_paths catalog/images.yaml

  run -0 bash "$matrix" select

  [[ $(< "$GITHUB_OUTPUT") == "images=$IMAGES_JSON" ]]
}

@test "select returns an empty matrix for unrelated changes" {
  prepare_selection
  commit_paths README.md

  run -0 bash "$matrix" select

  [[ $(< "$GITHUB_OUTPUT") == 'images=[]' ]]
}

@test "select falls back to every image when the base commit is unavailable" {
  prepare_selection

  BASE_SHA=missing-ref run -0 bash "$matrix" select

  [[ $output == *'Base commit unavailable; selecting all images'* ]]
  [[ $(< "$GITHUB_OUTPUT") == "images=$IMAGES_JSON" ]]
}

@test "select returns every image when changed-only is disabled" {
  prepare_selection

  CHANGED_ONLY=false run -0 bash "$matrix" select

  [[ $(< "$GITHUB_OUTPUT") == "images=$IMAGES_JSON" ]]
}
