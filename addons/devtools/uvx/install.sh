#!/bin/sh
#
# Copyright (C) 2026 Red Hat, Inc.
#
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

set -eu

# Update the archive and license checksums when changing the release in addon.yaml.
readonly UV_LINUX_X86_64_GNU_SHA256="26978cb79bfc8ce241cbe9d991003bd83a261c4e585d54c8a02901ee4783f806"
readonly UV_LINUX_X86_64_MUSL_SHA256="c8fea3319e17287db480499fc84d24047001f5d556415e119101efefa16b1121"
readonly UV_LINUX_AARCH64_GNU_SHA256="749fd234af76f25cbcce0d2d2e9be86e3c0d66fbfe41d8154f29f29b9face1fe"
readonly UV_LINUX_AARCH64_MUSL_SHA256="c77507dc9736990c165d85d770dd71429145adbca18e26e08a0576d095521511"
readonly UV_LICENSE_APACHE_SHA256="c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4"
readonly UV_LICENSE_MIT_SHA256="1cc45f0d9906624c92d834f7890c75f1f6fc6e5216743a8a26cb089dd0ca72b3"

uv_version="${ADDON_VERSION:?Set ADDON_VERSION from addon.yaml}"
machine=$(uname -m)
case "$machine" in
    x86_64) arch=x86_64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) echo "Unsupported architecture: $machine" >&2; exit 1 ;;
esac
case "${1:-}" in
    glibc) libc=gnu ;;
    musl) libc=musl ;;
    *) echo "Usage: $0 <glibc|musl>" >&2; exit 1 ;;
esac
case "$arch-$libc" in
    x86_64-gnu) checksum="$UV_LINUX_X86_64_GNU_SHA256" ;;
    x86_64-musl) checksum="$UV_LINUX_X86_64_MUSL_SHA256" ;;
    aarch64-gnu) checksum="$UV_LINUX_AARCH64_GNU_SHA256" ;;
    aarch64-musl) checksum="$UV_LINUX_AARCH64_MUSL_SHA256" ;;
esac

release_dir="uv-$arch-unknown-linux-$libc"
archive="$release_dir.tar.gz"
release_url="https://github.com/astral-sh/uv/releases/download/$uv_version"
source_url="https://raw.githubusercontent.com/astral-sh/uv/$uv_version"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
cd "$tmp_dir"

curl -fsSL "$release_url/$archive" -o "$archive"
curl -fsSL "$source_url/LICENSE-APACHE" -o LICENSE-APACHE
curl -fsSL "$source_url/LICENSE-MIT" -o LICENSE-MIT
sha256sum -c - <<EOF
$checksum  $archive
$UV_LICENSE_APACHE_SHA256  LICENSE-APACHE
$UV_LICENSE_MIT_SHA256  LICENSE-MIT
EOF

tar -xzf "$archive" "$release_dir/uv" "$release_dir/uvx"
bin_dir=/tmp/rootfs/usr/local/bin
license_dir=/tmp/rootfs/usr/local/share/licenses/uvx
mkdir -p "$bin_dir" "$license_dir"
install -m 0755 "$release_dir/uv" "$release_dir/uvx" "$bin_dir/"
install -m 0644 LICENSE-APACHE LICENSE-MIT "$license_dir/"
