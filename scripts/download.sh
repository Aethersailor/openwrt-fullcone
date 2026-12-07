#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0

download_openwrt() {
    local url=$1 file=$2 timeout=$3 attempt
    : > "$file"
    for attempt in 1 2 3; do
        if curl --http1.1 --fail --silent --show-error --location --connect-timeout 15 \
            --max-time "$timeout" --continue-at - --output "$file" "$url"; then
            return 0
        fi
    done
    return 1
}
