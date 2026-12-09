#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
set -eu

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

[ "$(id -u)" = 0 ] || fail '请以 root 运行安装脚本。'
case "${1:-}" in
    ''|--luci) ;;
    *) fail '用法：sh install.sh [--luci]' ;;
esac

cd "$(dirname "$0")"
sha256sum -c SHA256SUMS

read_manifest() {
    jsonfilter -i manifest.json -e "$1"
}

board=$(ubus call system board)
target=$(printf '%s\n' "$board" | jsonfilter -e '@.release.target')
version=$(printf '%s\n' "$board" | jsonfilter -e '@.release.version')
revision=$(printf '%s\n' "$board" | jsonfilter -e '@.release.revision')
. /etc/openwrt_release
arch=$DISTRIB_ARCH
kernel=$(apk list --installed --manifest kernel)
kernel=${kernel#kernel }

[ "$target" = "$(read_manifest '@.target')" ] || fail "软件包目标与设备不符（$target）。"
[ "$arch" = "$(read_manifest '@.arch')" ] || fail "APK 架构与设备不符（$arch）。"
[ "$version" = "$(read_manifest '@.version')" ] &&
[ "$revision" = "$(read_manifest '@.revision')" ] || fail "固件版本与批次不符（$version $revision）。"
[ "$kernel" = "$(read_manifest '@.kernel')" ] || fail "内核 ABI 与批次不符（$kernel）。"

install_luci=${1:-}
set --
for name in kmod-nft-fullcone libnftnl11 nftables-json luci-app-fullcone luci-i18n-fullcone-zh-cn; do
    case "$name:$install_luci" in
        luci-*:) continue ;;
    esac
    file=$(read_manifest "@.packages[@.name=\"$name\"].file")
    [ -f "$file" ] || fail "找不到 $name 的 APK。"
    set -- "$@" "./$file"
done

apk --keys-dir "$(pwd)" verify "$@"
cp openwrt-fullcone.pem /etc/apk/keys/openwrt-fullcone.pem
if [ "$install_luci" = --luci ]; then
    set -- "$@" luci
fi
apk add "$@"
