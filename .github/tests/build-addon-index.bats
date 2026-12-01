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
  export FIXTURE="$BATS_TEST_TMPDIR/fixture"
  mkdir -p "$FIXTURE/bin"
  install -m 0755 "$BATS_TEST_DIRNAME/fixtures/build-addon-index-stub" "$FIXTURE/bin/buildah"
  export PATH="$FIXTURE/bin:$PATH"
  export IMAGE_NAME=localhost/addon
  export BUILD_CONTEXT=.
  export VARIANTS_JSON='[{"containerfile":"Containerfile"}]'
  build_index="$BATS_TEST_DIRNAME/../scripts/build-addon-index.sh"
  libc_annotation=ai.openkaiden.openshell-build-image.libc
}

# Return the descriptors in a different order from the build calls.
prepare_libc_index() {
  local arm64_musl_annotation=${1:-musl}
  VARIANTS_JSON='[
    {"containerfile":"Containerfile.glibc","libc":"glibc"},
    {"containerfile":"Containerfile.musl","libc":"musl"}
  ]'
  cat > "$FIXTURE/index.json" <<EOF
{
  "manifests": [
    {
      "platform": {"os": "linux", "architecture": "arm64"},
      "annotations": {"$libc_annotation": "$arm64_musl_annotation"}
    },
    {
      "platform": {"os": "linux", "architecture": "amd64"},
      "annotations": {"$libc_annotation": "musl"}
    },
    {
      "platform": {"os": "linux", "architecture": "arm64"},
      "annotations": {"$libc_annotation": "glibc"}
    },
    {
      "platform": {"os": "linux", "architecture": "amd64"},
      "annotations": {"$libc_annotation": "glibc"}
    }
  ]
}
EOF
}

@test "builds and indexes both architectures without libc annotations" {
  cat > "$FIXTURE/index.json" <<'EOF'
{
  "manifests": [
    {"platform": {"os": "linux", "architecture": "amd64"}},
    {"platform": {"os": "linux", "architecture": "arm64"}}
  ]
}
EOF
  BUILD_CONTEXT='./build context' VARIANTS_JSON='[{"containerfile":"./build context/Containerfile"}]' \
    run -0 "$build_index"

  diff -u - "$FIXTURE/calls" <<'EOF'
buildah manifest create localhost/addon:next
buildah bud --format oci --platform linux/amd64 --file ./build\ context/Containerfile --tag localhost/addon:amd64 ./build\ context
buildah manifest add localhost/addon:next localhost/addon:amd64
buildah bud --format oci --platform linux/arm64 --file ./build\ context/Containerfile --tag localhost/addon:arm64 ./build\ context
buildah manifest add localhost/addon:next localhost/addon:arm64
buildah manifest inspect localhost/addon:next
EOF
}

@test "builds and indexes both architectures for each libc" {
  prepare_libc_index

  run -0 "$build_index"

  diff -u - "$FIXTURE/calls" <<EOF
buildah manifest create localhost/addon:next
buildah bud --format oci --platform linux/amd64 --file Containerfile.glibc --tag localhost/addon:amd64-glibc .
buildah manifest add --annotation $libc_annotation=glibc localhost/addon:next localhost/addon:amd64-glibc
buildah bud --format oci --platform linux/arm64 --file Containerfile.glibc --tag localhost/addon:arm64-glibc .
buildah manifest add --annotation $libc_annotation=glibc localhost/addon:next localhost/addon:arm64-glibc
buildah bud --format oci --platform linux/amd64 --file Containerfile.musl --tag localhost/addon:amd64-musl .
buildah manifest add --annotation $libc_annotation=musl localhost/addon:next localhost/addon:amd64-musl
buildah bud --format oci --platform linux/arm64 --file Containerfile.musl --tag localhost/addon:arm64-musl .
buildah manifest add --annotation $libc_annotation=musl localhost/addon:next localhost/addon:arm64-musl
buildah manifest inspect localhost/addon:next
EOF
}

@test "rejects invalid variant lists before invoking Buildah" {
  local variants
  for variants in \
    '[]' \
    '[{"containerfile":""}]' \
    '[{"containerfile":"Containerfile","libc":"invalid/libc"}]' \
    '[{"containerfile":"Containerfile"},{"containerfile":"Containerfile.musl","libc":"musl"}]' \
    '[{"containerfile":"Containerfile.musl","libc":"musl"},{"containerfile":"Other","libc":"musl"}]'
  do
    VARIANTS_JSON="$variants" run -1 "$build_index"
    [[ ! -e $FIXTURE/calls ]]
  done
}

@test "stops before adding the image when a build fails" {
  STUB_BUILDAH_BUD_STATUS=17 run -17 "$build_index"

  diff -u - "$FIXTURE/calls" <<'EOF'
buildah manifest create localhost/addon:next
buildah bud --format oci --platform linux/amd64 --file Containerfile --tag localhost/addon:amd64 .
EOF
}

@test "rejects an inspected manifest missing a platform" {
  cat > "$FIXTURE/index.json" <<'EOF'
{"manifests": [{"platform": {"os": "linux", "architecture": "amd64"}}]}
EOF

  run -1 "$build_index"

  grep -Fx 'buildah manifest inspect localhost/addon:next' "$FIXTURE/calls"
}

@test "rejects an inspected manifest with an incorrect libc annotation" {
  prepare_libc_index glibc

  run -1 "$build_index"

  grep -Fx 'buildah manifest inspect localhost/addon:next' "$FIXTURE/calls"
}
