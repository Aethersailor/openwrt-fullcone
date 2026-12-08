#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -Eeuo pipefail
trap 'printf "Failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/download.sh"
plan=${1:?build plan required}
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
release_bump=$((100 + ${GITHUB_RUN_NUMBER:-0}))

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
cp -a "$repo/package/fullconenat-nft" "$work/fullcone/"
ln -s "$repo/package/luci-app-fullcone" "$work/fullcone/luci-app-fullcone"
module="$work/fullcone/fullconenat-nft"
imm_module="$imm/package/network/utils/fullconenat-nft"
cp -- "$imm_module/patches/"*.patch "$module/patches/"
# Keep the official-kernel notifier fix after the ImmortalWrt module patches.
mv -- "$module/patches/020-preserve-conntrack-notifier.patch" "$module/patches/999-preserve-conntrack-notifier.patch"
sed -i -E '/^PKG_(SOURCE_URL|SOURCE_DATE|SOURCE_VERSION|MIRROR_HASH):=/d' "$module/Makefile"
sed -i -e "/^PKG_SOURCE_PROTO:=git/r $imm/module-source" \
    -e "s/^PKG_RELEASE:=4$/PKG_RELEASE:=$((4 + release_bump))/" "$module/Makefile"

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

for recipe in libs/libnftnl network/utils/nftables; do
    name=${recipe##*/}
    directory="feeds/base/$recipe"
    mkdir -p "$directory/patches"
    cp -- "$imm/package/$recipe/patches/"*.patch "$directory/patches/"
    release=$(sed -n 's/^PKG_RELEASE:=\([0-9]\+\)$/\1/p' "$directory/Makefile")
    [[ $release =~ ^[0-9]+$ ]]
    sed -i "s/^PKG_RELEASE:=$release$/PKG_RELEASE:=$((release + release_bump))/" "$directory/Makefile"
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

apk=staging_dir/host/bin/apk
for name in kmod-nft-fullcone libnftnl11 nftables-json luci-app-fullcone luci-i18n-fullcone-zh-cn; do
    mapfile -t candidates < <(find bin -type f -name "$name-[0-9]*.apk")
    if [[ ${#candidates[@]} != 1 ]]; then
        echo "Expected exactly one $name APK, got ${#candidates[@]}." >&2
        exit 1
    fi
    file=${candidates[0]}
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
    jq -c --arg file "$filename" '{name, version, arch, depends, file:$file}' \
        <<< "$info" >> "$work/apk-info.jsonl"
done

jq --slurpfile packages "$work/apk-info.jsonl" --arg source "$(git -C "$repo" rev-parse HEAD)" \
    --arg commit "$sdk_commit" --arg module_vermagic "$module_vermagic" \
    '. + {repository_commit:$source, openwrt_commit:$commit, module_vermagic:$module_vermagic,
          packages:$packages}' "$plan" > "$out/manifest.json"

cp -- "$repo/keys/openwrt-fullcone.pem" "$repo/scripts/install.sh" \
    "$repo/package/luci-app-fullcone/root/usr/libexec/fullcone" "$out/"
