#!/usr/bin/env bash

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
files=(image.tar.gz docker-compose.yml deploy.sh image-id)

if [[ ${1:-} == --receive && $# == 2 ]]; then
  release=$2
  action=receive
elif [[ $# == 1 || ( $# == 2 && ( $2 == --check || $2 == --rollback ) ) ]]; then
  release=$1
  action=${2:-deploy}
else
  printf 'Usage: %s RELEASE [--check|--rollback]\n' "$0" >&2
  exit 1
fi

if [[ ! $release =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}-[1-9][0-9]*$ ]]; then
  printf 'Invalid release ID: %s\n' "$release" >&2
  exit 1
fi

release_dir="$root/releases/$release"
if [[ $action == receive ]]; then
  umask 077
  mkdir -p -- "$root/releases"
  incoming=$(mktemp -d -- "$root/releases/.incoming.XXXXXXXX")
  trap 'rm -rf -- "$incoming"' EXIT
  tar -xf - -C "$incoming" --keep-old-files -- "${files[@]}" SHA256SUMS
  mv -nT -- "$incoming" "$release_dir"
  if [[ -d $incoming ]]; then
    printf 'Release already exists: %s\n' "$release" >&2
    exit 1
  fi
  exit 0
fi

cd -- "$release_dir"
for file in "${files[@]}" SHA256SUMS; do
  if [[ ! -f $file || -L $file ]]; then
    printf 'Expected a regular file in release %s: %s\n' "$release" "$file" >&2
    exit 1
  fi
done

if ! cmp -s <(cut -c 67- SHA256SUMS) <(printf '%s\n' "${files[@]}"); then
  printf 'Unexpected checksum manifest in release %s.\n' "$release" >&2
  exit 1
fi
sha256sum --check --strict SHA256SUMS

exec bash ./deploy.sh "$root" "$release" "$action"
