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

# Run with `bats .github/tests/verify-addon.bats` on Linux with Bash 4.4+, jq, yq v4,
# and the verifier's GNU filesystem utilities.

# Give each test its own working directory and put the command stubs on PATH.
setup() {
  bats_require_minimum_version 1.5.0
  local tool
  export FIXTURE="$BATS_TEST_TMPDIR/fixture"
  export TMPDIR="$FIXTURE/tmp"
  mkdir -p "$FIXTURE/bin" "$TMPDIR"
  for tool in podman curl skopeo builder; do
    ln -s "$BATS_TEST_DIRNAME/fixtures/verify-addon-stub" "$FIXTURE/bin/$tool"
  done
  export PATH="$FIXTURE/bin:$PATH"
  verifier="$BATS_TEST_DIRNAME/../scripts/verify-addon.sh"
  index=localhost/addon:next
  addon_dir="$FIXTURE/addon"
  image_catalog="$FIXTURE/images.yaml"
  base_names=(ubi10 alpine3)
  glibc_image=example.test/glibc@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  musl_image=example.test/musl@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
}

# Prepare a valid check fixture with two base images, two addon variants, and the
# expected targets. Passing a libc adds that annotation to both variants.
prepare_check() {
  local suffix=${1:+-$1} arch
  if [[ -n $suffix ]]; then
    cat > "$FIXTURE/index.json" <<EOF
{
  "manifests": [
    {
      "platform": {"os": "linux", "architecture": "amd64"},
      "annotations": {"ai.openkaiden.openshell-build-image.libc": "$1"}
    },
    {
      "platform": {"os": "linux", "architecture": "arm64"},
      "annotations": {"ai.openkaiden.openshell-build-image.libc": "$1"}
    },
    {"platform": {"os": "windows", "architecture": "amd64"}}
  ]
}
EOF
  else
    cat > "$FIXTURE/index.json" <<'EOF'
{
  "manifests": [
    {"platform": {"os": "linux", "architecture": "amd64"}},
    {"platform": {"os": "linux", "architecture": "arm64"}},
    {"platform": {"os": "windows", "architecture": "amd64"}}
  ]
}
EOF
  fi
  mkdir -p "$FIXTURE/amd64$suffix/usr/bin" "$FIXTURE/base/etc" \
    "$FIXTURE/base/usr/bin"
  printf 'amd64 addon binary\n' > "$FIXTURE/amd64$suffix/usr/bin/tool"
  chmod 755 "$FIXTURE/amd64$suffix/usr/bin/tool"
  chmod 750 "$FIXTURE/amd64$suffix/usr/bin"
  ln -s tool "$FIXTURE/amd64$suffix/usr/bin/alias"
  cp -pR "$FIXTURE/amd64$suffix" "$FIXTURE/arm64$suffix"
  # Distinct contents let the filesystem check detect a wrong architecture.
  printf 'arm64 addon binary\n' > "$FIXTURE/arm64$suffix/usr/bin/tool"
  printf 'base configuration\n' > "$FIXTURE/base/etc/base.conf"
  printf 'base binary\n' > "$FIXTURE/base/usr/bin/tool"
  chmod 755 "$FIXTURE/base/usr/bin"
  # Overlay each addon on the base, replacing the tool and applying the addon's
  # permissions to the shared bin directory.
  for arch in amd64 arm64; do
    mkdir "$FIXTURE/target-$arch"
    cp -pR "$FIXTURE/base/." "$FIXTURE/target-$arch"
    cp -pR "$FIXTURE/$arch$suffix/." "$FIXTURE/target-$arch"
    chmod 750 "$FIXTURE/target-$arch/usr/bin"
  done
  mkdir "$addon_dir"
  cat > "$addon_dir/inventory.yaml" <<EOF
common:
  /usr/bin/tool: null
  /usr/bin/alias: tool
variants:
  amd64$suffix: {}
  arm64$suffix: {}
EOF
  printf '%s\n' '#!/bin/sh' 'exit 0' > "$addon_dir/test.sh"
  chmod 600 "$addon_dir/test.sh"
  cat > "$image_catalog" <<EOF
ubi10:
  image: $glibc_image
  libc: glibc
  packageManager: dnf
alpine3:
  image: $musl_image
  libc: musl
  packageManager: apk
builder-only:
  image: example.test/builder@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
  libc: glibc
  packageManager: dnf
EOF
}

# Invoke the check command with the fixture paths and forward Bats run options.
run_check() {
  run "$@" bash "$verifier" check "$index" "$addon_dir" "$image_catalog" \
    "$FIXTURE/bin/builder" oci:/test/addon:pr "${base_names[@]}"
}

# Exercise NUL-delimited scanning with spaces and a newline in the filename.
# Check the file's checksum and metadata alongside the link's raw target.
@test "scan records the hash, mode and ownership of files without following symlinks" {
  local bin="$FIXTURE/amd64/bin" uid
  local filename=$'file with spaces\nand a newline'
  mkdir -p "$bin"
  chmod =755 "$bin"
  printf abc > "$bin/$filename"
  chmod 751 "$bin/$filename"
  # Create the link with mode 777 regardless of the runner's umask.
  (
    umask 000
    ln -s "$filename" "$bin/link"
  )
  uid=$(id -u)

  run -0 bash "$verifier" scan localhost/addon:amd64

  jq -S . > "$FIXTURE/expected.json" <<EOF
{
  "/bin": {
    "type": "d",
    "mode": "755",
    "uid": $uid,
    "gid": $(stat -c %g "$bin"),
    "value": null
  },
  "/bin/file with spaces\nand a newline": {
    "type": "f",
    "mode": "751",
    "uid": $uid,
    "gid": $(stat -c %g "$bin/$filename"),
    "value": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  },
  "/bin/link": {
    "type": "l",
    "mode": "777",
    "uid": $uid,
    "gid": $(stat -c %g "$bin/link"),
    "value": "file with spaces\nand a newline"
  }
}
EOF
  jq -S . <<< "$output" > "$FIXTURE/actual.json"
  diff -u "$FIXTURE/expected.json" "$FIXTURE/actual.json"
  grep -Fx 'podman image unmount localhost/addon:amd64' "$FIXTURE/calls"
}

# A raw 0xff would be replaced during JSON conversion. Check that the scan
# rejects the target first and still releases the mount and scratch directory.
@test "scan rejects an invalid UTF-8 symlink target and unmounts the image" {
  mkdir "$FIXTURE/amd64"
  ln -s $'\xff' "$FIXTURE/amd64/link"

  run -1 bash "$verifier" scan localhost/addon:amd64

  [[ $output == *'contains a path or symlink target with invalid UTF-8'* ]]
  grep -Fx 'podman image unmount localhost/addon:amd64' "$FIXTURE/calls"
  [[ -d $TMPDIR && -z $(ls -A "$TMPDIR") ]]
}

# Share a regular file across variants. Keep the symlink with different targets
# and the musl-only file in their respective variant mappings. Include a Windows
# descriptor to exercise the verifier's platform filter.
@test "inventory writes YAML with common paths and variant-specific symlinks" {
  cat > "$FIXTURE/index.json" <<'EOF'
{
  "manifests": [
    {
      "platform": {"os": "linux", "architecture": "arm64"},
      "annotations": {"ai.openkaiden.openshell-build-image.libc": "musl"}
    },
    {
      "platform": {"os": "linux", "architecture": "amd64"},
      "annotations": {"ai.openkaiden.openshell-build-image.libc": "glibc"}
    },
    {"platform": {"os": "windows", "architecture": "amd64"}}
  ]
}
EOF
  mkdir -p "$FIXTURE/"{amd64-glibc,arm64-musl}/bin
  touch "$FIXTURE/"{amd64-glibc,arm64-musl}/bin/tool "$FIXTURE/arm64-musl/bin/musl-only"
  ln -s tool "$FIXTURE/amd64-glibc/bin/alias"
  ln -s musl-only "$FIXTURE/arm64-musl/bin/alias"

  run -0 --separate-stderr bash "$verifier" inventory "$index"

  diff -u - <(printf '%s\n' "$output") <<'EOF'
common:
  /bin/tool: null
variants:
  amd64-glibc:
    /bin/alias: tool
  arm64-musl:
    /bin/alias: musl-only
    /bin/musl-only: null
EOF
}

# Use a FIFO to exercise the diagnostic for an unsupported payload entry.
@test "inventory rejects unsupported file types" {
  cat > "$FIXTURE/index.json" <<'EOF'
{
  "manifests": [
    {"platform": {"os": "linux", "architecture": "amd64"}},
    {"platform": {"os": "windows", "architecture": "amd64"}}
  ]
}
EOF
  mkdir "$FIXTURE/amd64"
  mkfifo "$FIXTURE/amd64/pipe"

  run ! bash "$verifier" inventory "$index"

  [[ $output == *'unexpected file type p'* ]]
}

# Omit the arm64 key from the inventory. Every Linux variant needs a key,
# including variants whose paths all appear in common.
@test "check rejects an inventory missing a platform" {
  prepare_check
  cat > "$addon_dir/inventory.yaml" <<'EOF'
common: {}
variants:
  amd64: {}
EOF

  run_check -1

  [[ $output == *'Inventory does not cover the variants'* ]]
}

# Declare the same regular file in both mappings to check that the overlap
# is rejected even when the values agree.
@test "check rejects a path declared in common and in a variant" {
  prepare_check
  cat > "$addon_dir/inventory.yaml" <<'EOF'
common:
  /usr/bin/tool: null
variants:
  amd64:
    /usr/bin/tool: null
  arm64: {}
EOF

  run_check -1

  [[ $output == *'Inventory paths listed in both common and a variant:'*$'\namd64: /usr/bin/tool'* ]]
}

# Declare a nonexistent path, omit an installed file, and give the alias the
# wrong target. Check that all three diagnostics appear before registry startup.
@test "check reports missing, unexpected and mismatched inventory entries" {
  prepare_check
  cat > "$addon_dir/inventory.yaml" <<'EOF'
common:
  /usr/bin/missing: null
  /usr/bin/alias: wrong
variants:
  amd64: {}
  arm64: {}
EOF

  run_check -1

  [[ $output == *'amd64 inventory differs from the addon payload'* ]]
  [[ $output == *'missing file: /usr/bin/missing'* ]]
  [[ $output == *'unexpected file: /usr/bin/tool'* ]]
  [[ $output == *'incorrect file type or symlink target: /usr/bin/alias'* ]]
  ! grep -Fq 'podman run --detach' "$FIXTURE/calls"
}

# Replace the base image digest with a mutable tag to isolate digest validation.
@test "check rejects a base image without a pinned digest" {
  prepare_check
  yq -i '.ubi10.image = "example.test/glibc:latest"' "$image_catalog"

  run_check -1

  [[ $output == *"Invalid verification base images (ubi10 alpine3) in $image_catalog"* ]]
}

@test "check rejects a missing addon test script before starting the registry" {
  prepare_check
  rm "$addon_dir/test.sh"

  run_check -1

  [[ $output == *"Expected a readable addon test script at $addon_dir/test.sh"* ]]
  ! grep -Fq 'podman run --detach' "$FIXTURE/calls"
}

# Pair a musl-only index with a glibc base and check that verification stops
# before starting the registry.
@test "check rejects bases that do not cover the index libc variants" {
  prepare_check musl
  base_names=(ubi10)

  run_check -1

  [[ $output == *"Verification bases do not cover the addon variants in $index"* ]]
  ! grep -Fq 'podman run --detach' "$FIXTURE/calls"
}

# Check that each build receives its architecture's matching base image ID and
# runs the addon test script offline.
@test "check runs test.sh on both architectures using only matching libc bases" {
  local command
  local -a commands
  prepare_check musl

  run_check -0

  diff -u - <(grep '^podman pull ' "$FIXTURE/calls" | LC_ALL=C sort) <<EOF
podman pull --quiet --platform linux/amd64 $musl_image
podman pull --quiet --platform linux/arm64 $musl_image
EOF
  grep -F 'builder --runtime podman --from base-amd64 --addon 127.0.0.1:5001/addon:verify ' "$FIXTURE/calls"
  grep -F 'builder --runtime podman --from base-arm64 --addon 127.0.0.1:5001/addon:verify ' "$FIXTURE/calls"
  mapfile -t commands < <(grep '^podman run --rm ' "$FIXTURE/calls")
  [[ ${#commands[@]} -eq 2 ]]
  [[ ${commands[0]} == *' --platform linux/amd64 '* ]]
  [[ ${commands[1]} == *' --platform linux/arm64 '* ]]
  for command in "${commands[@]}"; do
    [[ $command == *' --network none '* ]]
    [[ $command == *' --pull=never '* ]]
    [[ $command =~ ' --entrypoint /bin/sh localhost/addon-verification:'[^[:space:]]+' /tmp/addon-test.sh'$ ]]
  done
  grep -Fx 'podman rm --force --ignore test-registry' "$FIXTURE/calls"
  [[ -d $TMPDIR && -z $(ls -A "$TMPDIR") ]]
}

# Use architecture-only tags and restore the base's permissions on the shared
# bin directory. Every selected base and architecture should pass with the base metadata.
@test "check verifies an unannotated index on every selected base with shared base directory permissions" {
  prepare_check
  chmod 755 "$FIXTURE/"target-{amd64,arm64}/usr/bin

  run_check -0

  diff -u - <(grep '^podman pull ' "$FIXTURE/calls" | LC_ALL=C sort) <<EOF
podman pull --quiet --platform linux/amd64 $glibc_image
podman pull --quiet --platform linux/amd64 $musl_image
podman pull --quiet --platform linux/arm64 $glibc_image
podman pull --quiet --platform linux/arm64 $musl_image
EOF
}

# Rename the alias, replace the tool with equal-length content, and change a
# base file and directory mode. Check each diagnostic before test.sh runs.
@test "check reports missing payload files and unintended filesystem changes" {
  prepare_check
  mv "$FIXTURE/target-amd64/usr/bin/alias" "$FIXTURE/target-amd64/usr/bin/unexpected"
  printf 'amd64 wrong binary\n' > "$FIXTURE/target-amd64/usr/bin/tool"
  printf 'different configuration\n' > "$FIXTURE/target-amd64/etc/base.conf"
  chmod 700 "$FIXTURE/target-amd64/usr/bin"

  run_check -1

  [[ $output == *'missing addon file: /usr/bin/alias'* ]]
  [[ $output == *'file differs from addon payload: /usr/bin/tool'* ]]
  [[ $output == *'unexpected filesystem change: /usr/bin/unexpected'* ]]
  [[ $output == *'unexpected filesystem change: /etc/base.conf'* ]]
  grep -Fx 'unexpected filesystem change: /usr/bin' <<< "$output"
  ! grep -q '^podman run --rm ' "$FIXTURE/calls"
}

# Remove the executable bits while preserving the file contents to isolate the
# payload mode comparison.
@test "check rejects a payload file with different permissions" {
  prepare_check
  chmod 644 "$FIXTURE/target-amd64/usr/bin/tool"

  run_check -1

  [[ $output == *'file differs from addon payload: /usr/bin/tool'* ]]
}

# Force the test container to fail. Use its recorded arguments to check that
# the verifier removes the exact container and target image, plus the registry
# and temporary work files.
@test "check cleans up the failed test container, target image and registry" {
  local command name target
  prepare_check
  export STUB_RUN_STATUS=17

  run_check -1

  [[ $output == *'Addon test script failed in localhost/addon-verification:'* ]]
  command=$(grep '^podman run --rm ' "$FIXTURE/calls")
  [[ $command =~ ' --name '([^[:space:]]+) ]]
  name=${BASH_REMATCH[1]}
  [[ $command =~ ' --entrypoint /bin/sh '([^[:space:]]+)' /tmp/addon-test.sh'$ ]]
  target=${BASH_REMATCH[1]}
  grep -Fx "podman rm --force --ignore --time 0 $name" "$FIXTURE/calls"
  grep -Fx "podman image rm --ignore $target" "$FIXTURE/calls"
  grep -Fx 'podman rm --force --ignore test-registry' "$FIXTURE/calls"
  [[ -d $TMPDIR && -z $(ls -A "$TMPDIR") ]]
}
