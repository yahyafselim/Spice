#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd -P)"
umask 077
mkdir -p "$root/Local/Models" "$root/Prescience" "$root/workspace"
for template in "$root"/Setup/Prescience/*.md; do
    target="$root/Prescience/${template##*/}"
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        cp -n "$template" "$target"
    fi
done

"$root/build.sh"
