#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
shopt -s nullglob
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
batches=${1:?batch directory required}

signer=alpine@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2
key_dir=$(mktemp -d)
trap 'rm -f -- "$key_dir/private.pem"; rmdir -- "$key_dir"' EXIT
(umask 077; printf '%s\n' "${APK_SIGNING_KEY:?missing APK signing key}" > "$key_dir/private.pem")
unset APK_SIGNING_KEY
openssl pkey -in "$key_dir/private.pem" -pubout | cmp - "$repo/keys/openwrt-fullcone.pem"

# download-artifact extracts a lone batch directly into the destination.
plans=("$batches"/batch-*/manifest.json)
if [[ -f "$batches/manifest.json" ]]; then
    plans+=("$batches/manifest.json")
fi
if [[ ${#plans[@]} == 0 ]]; then
    echo 'No successful build artifacts to publish.' >&2
    exit 1
fi

for plan in "${plans[@]}"; do
    bundle=${plan%/*}
    tag=$(jq -er .tag "$plan")
    version=$(jq -er .version "$plan")
    target=$(jq -er .target "$plan")
    revision=$(jq -er .revision "$plan")
    kernel=$(jq -er .kernel "$plan")
    [[ $(jq -er .repository_commit "$plan") == "$GITHUB_SHA" ]]

    apks=("$bundle/"*.apk)
    [[ ${#apks[@]} == 5 ]]
    mapfile -t fresh < <(jq -r '.packages[] | select(.reused_from == null) | .file' "$plan")
    if (( ${#fresh[@]} )); then
        docker run --rm --network none --user "$(id -u):$(id -g)" \
            -v "$bundle:/batch" -v "$key_dir:/sign:ro" "$signer" \
            sh -ec '
                for file do
                    apk --allow-untrusted adbsign --reset-signatures --sign-key /sign/private.pem "/batch/$file"
                done
            ' sh "${fresh[@]}"
    fi
    docker run --rm --network none \
        -v "$bundle:/batch:ro" -v "$repo/keys:/keys:ro" "$signer" \
        sh -c 'apk --keys-dir /keys verify /batch/*.apk'
    (cd "$bundle"; sha256sum -- *.apk fullcone install.sh manifest.json openwrt-fullcone.pem > SHA256SUMS)

    cat > "$bundle/notes.md" <<EOF
官方 OpenWrt **$version** · **$target** · **$revision**

内核包版本 **$kernel**。请下载同一批次的附件，校验 SHA-256 后运行 **sh install.sh**。安装中文 LuCI 时使用 **sh install.sh --luci**。规则默认停用。

本批 APK 已通过包元数据、内核 ABI 和签名检查。使用及回退方式见仓库说明。
EOF

    args=()
    if [[ $version == SNAPSHOT ]]; then
        args+=(--prerelease --latest=false)
    fi

    if draft=$(gh release view "$tag" --json isDraft --jq .isDraft 2>/dev/null); then
        if [[ $draft == false ]]; then
            echo "Already published: $tag"
            continue
        fi
    else
        gh release create "$tag" --draft --target "$GITHUB_SHA" \
            --title "OpenWrt $version · $target · $revision" \
            --notes-file "$bundle/notes.md" "${args[@]}"
    fi

    gh release upload "$tag" --clobber "${apks[@]}" "$bundle/SHA256SUMS" \
        "$bundle/fullcone" "$bundle/install.sh" "$bundle/manifest.json" "$bundle/openwrt-fullcone.pem"
    gh release edit "$tag" --draft=false "${args[@]}"
done
