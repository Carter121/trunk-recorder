#!/usr/bin/env bash

set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

IMAGE_NAME="trunk-recorder-custom"
IMAGE_TAG="latest"

SETTINGS_FILE="./.env.build-and-send"
if [[ ! -r "$SETTINGS_FILE" ]]; then
  printf 'Create %s and set SSH_TARGET to an SSH alias or user@host.\n' "$SETTINGS_FILE" >&2
  exit 1
fi

source "$SETTINGS_FILE"
: "${SSH_TARGET:?Set SSH_TARGET in .env.build-and-send to an SSH alias or user@host.}"
SSH_DIRECTORY="${SSH_DIRECTORY:-trunk-recorder-deploy}"
REMOTE_LAUNCHER="${SSH_DIRECTORY%/}/deploy"
if [[ ! $REMOTE_LAUNCHER =~ ^[a-zA-Z0-9_./-]+$ || $REMOTE_LAUNCHER == -* ]]; then
  printf 'Set SSH_DIRECTORY to the launcher directory relative to the SSH home or an absolute path.\n' >&2
  exit 1
fi

exec 9<"$SETTINGS_FILE"
flock -n 9 || { printf 'A build is already in progress.\n' >&2; exit 1; }

BUILD_DATE="$(date +%F)"

BUILD_NUMBER=1

while [[ -e "${IMAGE_NAME}-${BUILD_DATE}-${BUILD_NUMBER}.tar.gz" ]]; do
  ((BUILD_NUMBER++))
done

RELEASE="${BUILD_DATE}-${BUILD_NUMBER}"
ARCHIVE_NAME="${IMAGE_NAME}-${RELEASE}.tar.gz"
BUNDLE=$(mktemp -d)
trap 'rm -rf -- "$BUNDLE"' EXIT

echo "Building ${IMAGE_NAME}:${IMAGE_TAG}..."

docker buildx build \
  --load \
  -t "${IMAGE_NAME}:${IMAGE_TAG}" \
  .

echo "Exporting image to ${ARCHIVE_NAME}..."

docker save "${IMAGE_NAME}:${IMAGE_TAG}" |
  gzip > "$BUNDLE/image.tar.gz"
mv -- "$BUNDLE/image.tar.gz" "$ARCHIVE_NAME"
ln -s -- "$PWD/$ARCHIVE_NAME" "$BUNDLE/image.tar.gz"

cp -- docker-compose.yml deploy/deploy.sh "$BUNDLE/"

#* Docker stores can report the config, manifest, or index digest as the image ID.
tar -xOzf "$ARCHIVE_NAME" manifest.json | python3 -c '
import json
from pathlib import PurePosixPath
import re
import sys

configs = {PurePosixPath(entry["Config"]).stem for entry in json.load(sys.stdin)
           if sys.argv[1] in (entry.get("RepoTags") or [])}
if len(configs) != 1 or not re.fullmatch(r"[0-9a-f]{64}", next(iter(configs))):
    sys.exit("Could not identify the saved image configuration.")
print("sha256:" + configs.pop())
' "${IMAGE_NAME}:${IMAGE_TAG}" > "$BUNDLE/image-id"
docker image inspect --format '{{.Id}}' "${IMAGE_NAME}:${IMAGE_TAG}" >> "$BUNDLE/image-id"
platform=$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "${IMAGE_NAME}:${IMAGE_TAG}")
if platform_id=$(docker image inspect --platform "$platform" --format '{{.Id}}' "${IMAGE_NAME}:${IMAGE_TAG}" 2>/dev/null); then
  printf '%s\n' "$platform_id" >> "$BUNDLE/image-id"
fi
(
  cd -- "$BUNDLE"
  sha256sum image.tar.gz docker-compose.yml deploy.sh image-id > SHA256SUMS
)

echo "Uploading release ${RELEASE} to ${SSH_TARGET}..."
tar -chf - -C "$BUNDLE" image.tar.gz docker-compose.yml deploy.sh image-id SHA256SUMS |
  ssh -o BatchMode=yes -- "$SSH_TARGET" "$REMOTE_LAUNCHER --receive $RELEASE"

echo "Staged release ${RELEASE}."
