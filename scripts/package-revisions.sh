#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0

# build.sh supplies the SDK apk tool, source tree and previous published bundle.
declare -A official_versions

latest_batch() {
    local project=$1 version=$2 target=$3 series='openwrt-[0-9.]+'
    [[ $version != SNAPSHOT ]] || series='snapshot-r[0-9]+-[0-9a-f]+'
    gh api --paginate "repos/$project/releases?per_page=100" |
        jq -sr --arg pattern "^$series-$target-[0-9a-f]{12}$" \
            'add | map(select(.draft == false and (.tag_name | test($pattern)))) | max_by(.published_at, .id).tag_name // empty'
}

published_field() {
    [[ -n $previous_tag ]] || return 0
    jq -er --arg name "$1" --arg field "$2" \
        '.packages[] | select(.name == $name) | .[$field]' "$previous/manifest.json"
}

set_package_release() {
    local recipe=$1 name=$2 upstream=$3 official last revision
    official=$(sed -n 's/^PKG_RELEASE:=\([0-9]\+\)$/\1/p' "$recipe")
    [[ $official =~ ^[0-9]+$ && -n $upstream ]]
    official_versions[$name]="$upstream-r$official"
    # Reserve the existing private range above the stock SDK package.
    revision=$((100 + official))
    last=$(published_field "$name" version)
    if [[ ${last%-r*} == "$upstream" && ${last##*-r} =~ ^[0-9]+$ ]]; then
        local old_revision=${last##*-r}
        if (( old_revision >= revision )); then
            revision=$((old_revision + 1))
        fi
    fi
    sed -i "s/^PKG_RELEASE:=$official$/PKG_RELEASE:=$revision/" "$recipe"
}

luci_version() {
    local name=$1 timestamp commit native last relation='>'
    shift
    # Match luci.mk's separate source and translation clocks, including in the staged feed.
    read -r timestamp commit < <(git -C "$repo/package/luci-app-fullcone" log -1 \
        --abbrev=7 --format='%ct %h' -- "$@") || return 1
    printf -v native '%s.%05d~%s' "$(date -u -d "@$timestamp" '+%y.%j')" "$((timestamp % 86400))" "$commit"
    last=$(published_field "$name" version) || return 1
    if [[ -n $last ]]; then
        relation=$("$apk" version -t "$native" "$last") || return 1
    fi
    if [[ $relation != '>' ]]; then
        if [[ $last =~ ^(.+)-r([0-9]+)$ ]]; then
            native="${BASH_REMATCH[1]}-r$((BASH_REMATCH[2] + 1))"
        else
            native="$last-r1"
        fi
    fi
    printf '%s\n' "$native"
}

apk_content_hash() {
    "$apk" adbdump --format json "$1" | jq -ceS '
        .info.version as $version
        | if .info.name == "nftables-json" and .info.provides then
            .info.provides |= map(if . == ("nftables=" + $version) then "nftables=@self" else . end)
          else . end
        | if (.info.name | startswith("luci-")) then del(.info.version)
          else .info.version |= sub("-r[0-9]+$"; "") end
        | if ((.info.origin // "") | startswith("/")) then .info.origin |= (split("/") | last) else . end
        | del(.info.hashes, .info["repo-commit"], .info["build-time"], .info["file-size"], .paths[]?.files[]?.mtime)
    ' | sha256sum | cut -d' ' -f1
}

package_to_publish() {
    local name=$1 candidate=$2 old file old_hash new_hash version official relation
    if [[ -n $previous_tag ]]; then
        file=$(published_field "$name" file) || return 1
        old="$previous/$file"
        old_hash=$(apk_content_hash "$old") || return 1
        new_hash=$(apk_content_hash "$candidate") || return 1
        if [[ $old_hash == "$new_hash" ]]; then
            official=${official_versions[$name]:-}
            relation='>'
            if [[ -n $official ]]; then
                version=$(published_field "$name" version) || return 1
                relation=$("$apk" version -t "$version" "$official") || return 1
            fi
            if [[ $relation == '>' ]]; then
                printf '%s\n' "$old"
                return
            fi
        fi
    fi
    printf '%s\n' "$candidate"
}
