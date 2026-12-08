#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/download.sh"
version=${1:?OpenWrt version required}
target=${2:?target required}
work=${3:?working directory required}
immortalwrt_input=${4:?ImmortalWrt input required}
export LC_ALL=C

arch=$(jq -er --arg target "$target" '.[$target]' "$repo/targets.json")
slug=${target//\//-}
if [[ $version == SNAPSHOT ]]; then
    channel=main
    path="/snapshots/targets/$target"
    primary=https://downloads.openwrt.org
    mirror=https://mirror-03.infra.openwrt.org
    prefix="openwrt-sdk-$slug"
elif [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    channel=release
    path="/releases/$version/targets/$target"
    primary=https://downloads.openwrt.org
    mirror=https://mirror-03.infra.openwrt.org
    prefix="openwrt-sdk-$version-$slug"
else
    echo "Unsupported OpenWrt version: $version" >&2
    exit 1
fi

immortalwrt=$(jq -ce . "$immortalwrt_input")
mkdir -p "$work"
cd "$work"

download_metadata() {
    local directory=$1 file
    # Some targets publish checksum manifests large enough to need ranged downloads.
    python3 "$repo/scripts/download-sdk.py" "$directory/sha256sums" sha256sums 1048576 >&2 ||
        download_openwrt "$directory/sha256sums" sha256sums 150 || return
    for file in sha256sums.asc profiles.json version.buildinfo feeds.buildinfo config.buildinfo; do
        download_openwrt "$directory/$file" "$file" 150 || return
    done
    gpgv --keyring "$PWD/openwrt.gpg" sha256sums.asc sha256sums >&2 || return
    awk '$2 ~ /^\*?(profiles\.json|version\.buildinfo|feeds\.buildinfo|config\.buildinfo)$/ { print }' \
        sha256sums > metadata.sha256 || return
    [[ $(wc -l < metadata.sha256) == 4 ]] && sha256sum -c metadata.sha256 >&2
}

gpg --batch --yes --dearmor --output openwrt.gpg "$repo/keys/openwrt-build.asc"
directory="$primary$path"
alternative="$mirror$path"
if ! download_metadata "$directory"; then
    directory="$mirror$path"
    alternative="$primary$path"
    download_metadata "$directory"
fi

revision=$(<version.buildinfo)
[[ $revision =~ ^r[0-9]+-[a-f0-9]{10,40}$ ]]
commit=$(jq -er --arg version "$version" --arg target "$target" --arg arch "$arch" \
    --arg revision "$revision" \
    'select(.version_number == $version and .target == $target and
            .arch_packages == $arch and .version_code == $revision) | (.git_commit // "")' \
    profiles.json)
if [[ -n $commit ]]; then
    [[ $commit =~ ^[a-f0-9]{40}$ && $commit == "${revision#*-}"* ]]
fi

sdk_line=$(awk -v prefix="${prefix}_" '
    { sub(/^\*/, "", $2) }
    index($2, prefix) == 1 && $2 ~ /\.Linux-x86_64\.tar\.zst$/ { print $1, $2 }
' sha256sums)
[[ -n $sdk_line && $sdk_line != *$'\n'* ]]
read -r sdk_sha sdk_file <<< "$sdk_line"
[[ $sdk_sha =~ ^[a-f0-9]{64}$ && $sdk_file =~ ^[[:alnum:]._-]+$ ]]
luci_commit=$(sed -n 's/^src-git luci [^ ]*\^\([a-f0-9]\{40\}\)$/\1/p' feeds.buildinfo)
[[ $luci_commit =~ ^[a-f0-9]{40}$ ]]
packages_commit=$(sed -n 's/^src-git packages [^ ]*\^\([a-f0-9]\{40\}\)$/\1/p' feeds.buildinfo)
[[ $packages_commit =~ ^[a-f0-9]{40}$ ]]

kernel_version=$(jq -er '.linux_kernel.version' profiles.json)
kernel_release=$(jq -er '.linux_kernel.release' profiles.json)
kernel_vermagic=$(jq -er '.linux_kernel.vermagic' profiles.json)
[[ $kernel_version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?$ &&
   $kernel_release =~ ^[0-9]+$ && $kernel_vermagic =~ ^[a-f0-9]{32}$ ]]
kernel="${kernel_version/-rc/_rc}~$kernel_vermagic-r$kernel_release"

recipe=$(git -C "$repo" ls-tree -r HEAD -- targets.json keys package patches scripts |
    sha256sum | cut -d' ' -f1)
batch=$(printf '%s\n' "$version" "$target" "$revision" "$sdk_sha" "$recipe" "$(jq -er .sha256 <<< "$immortalwrt")" |
    sha256sum | cut -c1-12)
if [[ $channel == main ]]; then
    tag="snapshot-$revision-$slug-$batch"
else
    tag="openwrt-$version-$slug-$batch"
fi

jq -n --arg channel "$channel" --arg version "$version" --arg target "$target" \
    --arg slug "$slug" --arg arch "$arch" --arg revision "$revision" \
    --arg commit "$commit" --arg luci "$luci_commit" --arg packages "$packages_commit" --arg kernel "$kernel" \
    --arg kernel_version "$kernel_version" --arg vermagic "$kernel_vermagic" \
    --arg sdk "$sdk_file" --arg sdk_url "$directory/$sdk_file" --arg sdk_alternative "$alternative/$sdk_file" --arg sdk_sha256 "$sdk_sha" \
    --arg recipe "$recipe" --arg tag "$tag" --argjson immortalwrt "$immortalwrt" \
    '{channel:$channel, version:$version, target:$target, target_id:$slug, arch:$arch,
      revision:$revision, openwrt_commit:$commit, luci_commit:$luci, packages_commit:$packages, kernel:$kernel,
      kernel_version:$kernel_version, openwrt_vermagic:$vermagic, sdk:$sdk,
      sdk_url:$sdk_url, sdk_alternative:$sdk_alternative, sdk_sha256:$sdk_sha256, recipe_sha256:$recipe, immortalwrt:$immortalwrt, tag:$tag}'
