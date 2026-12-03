#!/usr/bin/env bash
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

set -euo pipefail

# Configure the GitHub CLI download URL and archive checksums below.
# Update both archive checksums when changing the release in addon.yaml.
readonly GH_LINUX_AMD64_SHA256="4c806978ffce1cec70853302a56d70ac6da4f19bae7adca4e1a8ab00633dd91d"
readonly GH_LINUX_ARM64_SHA256="ee32df2323c8847f5fac6cb6b4b69ca75828e9329a8f22f677021f7b3306ce63"
readonly GH_RELEASES_URL="https://github.com/cli/cli/releases/download"

# Nothing else to configure below this line.
export HOME=/tmp
gh_version="${ADDON_VERSION:?Set ADDON_VERSION from addon.yaml}"
case "$(uname -m)" in
    x86_64) arch=amd64; checksum="$GH_LINUX_AMD64_SHA256" ;;
    aarch64|arm64) arch=arm64; checksum="$GH_LINUX_ARM64_SHA256" ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

# Upstream Linux binaries use CGO_ENABLED=0 and support both glibc and musl.
release_dir="gh_${gh_version}_linux_${arch}"
archive="${release_dir}.tar.gz"
release_url="${GH_RELEASES_URL}/v${gh_version}"
curl -fsSL "${release_url}/${archive}" -o "${tmp_dir}/${archive}"
if [[ ! "$checksum" =~ ^[[:xdigit:]]{64}$ ]]; then
    echo "Invalid SHA-256 checksum for ${archive}" >&2
    exit 1
fi
(
    cd "$tmp_dir"
    printf '%s  %s\n' "$checksum" "$archive" | sha256sum -c -
)

tar -xzf "${tmp_dir}/${archive}" -C "$tmp_dir" "${release_dir}/bin/gh" "${release_dir}/LICENSE"
install -D -m 0755 "${tmp_dir}/${release_dir}/bin/gh" /tmp/rootfs/usr/local/bin/gh
install -D -m 0644 "${tmp_dir}/${release_dir}/LICENSE" /tmp/rootfs/usr/local/share/licenses/github-cli/LICENSE
