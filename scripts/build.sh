#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail
trap 'printf "Failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/download.sh"
source "$repo/scripts/package-revisions.sh"
plan=$(realpath -- "${1:?build plan required}")
out=$(realpath -m "${2:?output directory required}")
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

version=$(jq -er .version "$plan")
expected_commit=$(jq -er .openwrt_commit "$plan")
luci_commit=$(jq -er .luci_commit "$plan")
packages_commit=$(jq -er .packages_commit "$plan")
linux_version=$(jq -er .kernel_version "$plan")
vermagic=$(jq -er .openwrt_vermagic "$plan")
kernel=$(jq -er .kernel "$plan")
arch=$(jq -er .arch "$plan")
sdk_file=$(jq -er .sdk "$plan")
imm_commit=$(jq -er .immortalwrt.commit "$plan")
imm_digest=$(jq -er .immortalwrt.sha256 "$plan")
project=${GITHUB_REPOSITORY:-Aethersailor/openwrt-fullcone}
previous_tag=$(latest_batch "$project" "$version" "$(jq -er .target_id "$plan")")
previous="$work/previous"
if [[ -n $previous_tag ]]; then
    gh release download "$previous_tag" --repo "$project" --dir "$previous"
    (cd "$previous"; sha256sum -c SHA256SUMS)
    jq -e --arg tag "$previous_tag" --arg arch "$arch" --slurpfile plan "$plan" \
        '.tag == $tag and .arch == $arch and .target == $plan[0].target and .channel == $plan[0].channel' \
        "$previous/manifest.json" >/dev/null
fi
unset GH_TOKEN

imm="$work/immortalwrt"
imm_input=$(bash "$repo/scripts/immortalwrt.sh" "$version" "$imm" "$imm_commit")
[[ $(jq -er .sha256 <<< "$imm_input") == "$imm_digest" ]]

verify_sdk() {
    printf '%s  %s\n' "$(jq -er .sdk_sha256 "$plan")" "$work/$sdk_file" | sha256sum -c -
}

download_sdk() {
    local url
    for url in "$@"; do
        if python3 "$repo/scripts/download-sdk.py" "$url" "$work/$sdk_file" && verify_sdk; then
            return
        fi
    done
    for url in "$@"; do
        if download_openwrt "$url" "$work/$sdk_file" 480 && verify_sdk; then
            return
        fi
    done
    return 1
}

download_sdk "$(jq -er .sdk_url "$plan")" "$(jq -er .sdk_alternative "$plan")"
tar --zstd -xf "$work/$sdk_file" -C "$work"
rm -- "$work/$sdk_file"
cd "$work/${sdk_file%.tar.zst}"
apk="$PWD/staging_dir/host/bin/apk"
if [[ -n $previous_tag ]]; then
    "$apk" --keys-dir "$repo/keys" verify "$previous/"*.apk
fi

sdk_base=$(awk '$1 == "src-git" && $2 == "--root=package" && $3 == "base" { print $4 }' \
    feeds.conf.default)
sdk_commit=${sdk_base##*^}
if [[ ! $sdk_commit =~ ^[a-f0-9]{40}$ && $version != SNAPSHOT &&
      $sdk_base == *";v$version" ]]; then
    sdk_commit=$(git ls-remote https://github.com/openwrt/openwrt.git \
        "refs/tags/v$version^{}" | cut -f1)
fi
# Tagged SDKs may report a firmware revision older than the base feed commit.
[[ $sdk_commit =~ ^[a-f0-9]{40}$ ]]
[[ -z $expected_commit || $sdk_commit == "$expected_commit" ]]
sdk_vermagic=$(sed -n '/^[[:space:]]*LINUX_VERMAGIC:=/p' include/kernel.mk | grep -Eo '[a-f0-9]{32}' | sort -u)
printf 'SDK base %s and OpenWrt ABI %s\n' "$sdk_commit" "$sdk_vermagic"
[[ $sdk_vermagic == "$vermagic" ]]

mapfile -t kernel_config < <(find build_dir -path "*/linux-$linux_version/.config" -type f)
[[ ${#kernel_config[@]} == 1 ]]
grep -Fx 'CONFIG_NF_CONNTRACK_EVENTS=y' "${kernel_config[0]}"

mkdir "$work/fullcone"
cp -a "$repo/package/fullconenat-nft" "$repo/package/luci-app-fullcone" "$work/fullcone/"
app_version=$(luci_version luci-app-fullcone . ':(exclude)po')
po_version=$(luci_version luci-i18n-fullcone-zh-cn po)
sed -i "/^include .*\/luci.mk/i PKG_SRC_VERSION:=$app_version\nPKG_PO_VERSION:=$po_version" \
    "$work/fullcone/luci-app-fullcone/Makefile"
module="$work/fullcone/fullconenat-nft"
imm_module="$imm/package/network/utils/fullconenat-nft"
cp -- "$imm_module/patches/"*.patch "$module/patches/"
# Keep the official-kernel notifier fix after the ImmortalWrt module patches.
mv -- "$module/patches/020-preserve-conntrack-notifier.patch" "$module/patches/999-preserve-conntrack-notifier.patch"
sed -i -E '/^PKG_(SOURCE_URL|SOURCE_DATE|SOURCE_VERSION|MIRROR_HASH):=/d' "$module/Makefile"
sed -i "/^PKG_SOURCE_PROTO:=git/r $imm/module-source" "$module/Makefile"
source_date=$(sed -n 's/^PKG_SOURCE_DATE:=//p' "$imm/module-source")
source_commit=$(sed -n 's/^PKG_SOURCE_VERSION:=//p' "$imm/module-source")
set_package_release "$module/Makefile" kmod-nft-fullcone \
    "${linux_version/-rc/_rc}.${source_date//-/.}~${source_commit:0:8}"

cat > feeds.conf <<EOF
src-git --root=package base https://github.com/openwrt/openwrt.git^$sdk_commit
src-git packages https://github.com/openwrt/packages.git^$packages_commit
src-git luci https://github.com/openwrt/luci.git^$luci_commit
src-link fullcone $work/fullcone
EOF

./scripts/feeds update -a
[[ $(git -C feeds/base rev-parse HEAD) == "$sdk_commit" ]]
[[ $(git -C feeds/luci rev-parse HEAD) == "$luci_commit" ]]
[[ $(git -C feeds/packages rev-parse HEAD) == "$packages_commit" ]]

for entry in 'libs/libnftnl libnftnl11' 'network/utils/nftables nftables-json'; do
    read -r recipe name <<< "$entry"
    directory="feeds/base/$recipe"
    mkdir -p "$directory/patches"
    cp -- "$imm/package/$recipe/patches/"*.patch "$directory/patches/"
    upstream=$(sed -n 's/^PKG_VERSION:=//p' "$directory/Makefile")
    set_package_release "$directory/Makefile" "$name" "$upstream"
done

libnftnl=feeds/base/libs/libnftnl/Makefile
if ! grep -Fqx 'PKG_FIXUP:=autoreconf' "$libnftnl"; then
    sed -i '/^PKG_RELEASE:=/a PKG_FIXUP:=autoreconf' "$libnftnl"
fi

./scripts/feeds update -i
./scripts/feeds install -p base libnftnl nftables
./scripts/feeds install -p fullcone fullconenat-nft luci-app-fullcone

cat > .config <<'EOF'
CONFIG_PACKAGE_kmod-nft-fullcone=m
CONFIG_PACKAGE_libnftnl=m
CONFIG_PACKAGE_nftables-json=m
CONFIG_PACKAGE_luci-app-fullcone=m
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG_PACKAGE_luci-i18n-fullcone-zh-cn=m
EOF

make defconfig
for name in kmod-nft-fullcone libnftnl nftables-json luci-app-fullcone luci-i18n-fullcone-zh-cn; do
    grep -E "^CONFIG_PACKAGE_$name=[ym]$" .config
done

make -j"$(nproc)" V=s package/fullconenat-nft/compile \
    package/libnftnl/compile package/nftables/compile package/luci-app-fullcone/compile

for name in kmod-nft-fullcone libnftnl11 nftables-json luci-app-fullcone luci-i18n-fullcone-zh-cn; do
    mapfile -t candidates < <(find bin -type f -name "$name-[0-9]*.apk")
    if [[ ${#candidates[@]} != 1 ]]; then
        echo "Expected exactly one $name APK, got ${#candidates[@]}." >&2
        exit 1
    fi
    file=$(package_to_publish "$name" "${candidates[0]}")
    reused_from=
    if [[ $file != "${candidates[0]}" ]]; then
        reused_from=$previous_tag
        printf 'Reusing %s from %s\n' "${file##*/}" "$reused_from"
    fi
    apk_arch=$arch
    [[ $name != luci-* ]] || apk_arch=noarch
    info=$("$apk" adbdump --format json "$file" | jq -cer .info)
    jq -e --arg name "$name" --arg arch "$apk_arch" \
        '.name == $name and .arch == $arch' <<< "$info" >/dev/null

    if [[ $name == kmod-nft-fullcone ]]; then
        jq -e --arg dep "kernel=$kernel" \
            '([.depends[] | select(startswith("kernel"))] == [$dep]) and
             (.depends | index("kmod-nf-conntrack-netlink") != null)' \
            <<< "$info" >/dev/null
        mkdir "$work/module"
        "$apk" --allow-untrusted extract --no-chown --destination "$work/module" "$file"
        module="$work/module/lib/modules/$linux_version/nft_fullcone.ko"
        test -s "$module"
        elf=$(readelf -h "$module")
        case $arch in
            x86_64) grep -Eq 'Machine:.*X86-64' <<< "$elf" ;;
            aarch64_*) grep -Eq 'Machine:.*AArch64' <<< "$elf" ;;
            *) echo "No ELF verification for $arch." >&2; exit 1 ;;
        esac
        module_vermagic=$(modinfo -F vermagic "$module")
        [[ ${module_vermagic%% *} == "$linux_version" ]]
    fi

    filename=${file##*/}
    # Keep the manifest and GitHub Release attachment names identical.
    filename=${filename//[^a-zA-Z0-9._-]/.}
    cp -- "$file" "$out/$filename"
    jq -c --arg file "$filename" --arg prior "$reused_from" \
        '{name, version, arch, depends, file:$file} + (if $prior == "" then {} else {reused_from:$prior} end)' \
        <<< "$info" >> "$work/apk-info.jsonl"
done

jq --slurpfile packages "$work/apk-info.jsonl" --arg source "$(git -C "$repo" rev-parse HEAD)" --arg previous "$previous_tag" \
    --arg commit "$sdk_commit" --arg module_vermagic "$module_vermagic" \
    '. + {repository_commit:$source, previous_tag:$previous, openwrt_commit:$commit, module_vermagic:$module_vermagic,
          packages:$packages}' "$plan" > "$out/manifest.json"

cp -- "$repo/keys/openwrt-fullcone.pem" "$repo/scripts/install.sh" \
    "$repo/package/luci-app-fullcone/root/usr/libexec/fullcone" "$out/"
