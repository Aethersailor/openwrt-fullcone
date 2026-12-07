#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

version=${1:?OpenWrt version required}
work=${2:?working directory required}
revision=${3:-}
if [[ $version == SNAPSHOT ]]; then
    branch=master
else
    branch="openwrt-${version%.*}"
fi
if [[ -z $revision ]]; then
    revision=$(git ls-remote --exit-code https://github.com/immortalwrt/immortalwrt.git "refs/heads/$branch" | cut -f1)
fi
[[ $revision =~ ^[a-f0-9]{40}$ ]]

mkdir -p "$work"
curl --fail --silent --show-error --location --retry 3 --max-time 90 \
    "https://codeload.github.com/immortalwrt/immortalwrt/tar.gz/$revision" |
    tar --wildcards --strip-components=1 -xz -C "$work" -- \
        '*/package/libs/libnftnl/patches/*fullcone*.patch' \
        '*/package/network/utils/nftables/patches/*fullcone*.patch' \
        '*/package/network/utils/fullconenat-nft/Makefile' \
        '*/package/network/utils/fullconenat-nft/patches/*.patch'

cd "$work"
sed -nE '/^PKG_(SOURCE_URL|SOURCE_DATE|SOURCE_VERSION|MIRROR_HASH):=/p' \
    package/network/utils/fullconenat-nft/Makefile > module-source
test "$(wc -l < module-source)" -eq 4
digest=$(
    { sha256sum module-source; find package -type f -name '*.patch' -print0 | sort -z | xargs -0 sha256sum; } |
        sha256sum | cut -d' ' -f1
)
jq -n --arg branch "$branch" --arg revision "$revision" --arg digest "$digest" \
    '{branch:$branch, commit:$revision, sha256:$digest}'
