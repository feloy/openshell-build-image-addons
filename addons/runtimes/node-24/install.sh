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

# Configure the release used below in addon.yaml and the builder images in
# catalog/images.yaml.

# Nothing else to configure below this line.
expected_version="v${ADDON_VERSION:?Set ADDON_VERSION from addon.yaml}"
actual_version=$(node --version)
if [ "$actual_version" != "$expected_version" ]; then
    printf 'Expected Node.js %s from addon.yaml, found %s in the builder image\n' \
        "$expected_version" "$actual_version" >&2
    exit 1
fi

mkdir -p /tmp/rootfs/usr/local/bin /tmp/rootfs/usr/local/lib/node-24 \
    /tmp/rootfs/usr/local/include /tmp/rootfs/usr/local/share

# Keep package-manager symlinks and their complete packages together.
cp -RP /usr/local/bin/node /usr/local/bin/npm /usr/local/bin/npx \
    /usr/local/bin/corepack /tmp/rootfs/usr/local/bin/
ln -s node /tmp/rootfs/usr/local/bin/nodejs
cp -RP /usr/local/lib/node_modules /tmp/rootfs/usr/local/lib/
# Local headers let node-gyp build native modules without fetching them again.
cp -RP /usr/local/include/node /tmp/rootfs/usr/local/include/
cp -RP /usr/local/share/doc /usr/local/share/man /tmp/rootfs/usr/local/share/
