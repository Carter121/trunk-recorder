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
SSH_DIRECTORY="${SSH_DIRECTORY:-~/}"

BUILD_DATE="$(date +%F)"

BUILD_NUMBER=1

while [[ -e "${IMAGE_NAME}-${BUILD_DATE}-${BUILD_NUMBER}.tar.gz" ]]; do
  ((BUILD_NUMBER++))
done

ARCHIVE_NAME="${IMAGE_NAME}-${BUILD_DATE}-${BUILD_NUMBER}.tar.gz"

echo "Building ${IMAGE_NAME}:${IMAGE_TAG}..."

docker buildx build \
  --load \
  -t "${IMAGE_NAME}:${IMAGE_TAG}" \
  .

echo "Exporting image to ${ARCHIVE_NAME}..."

docker save "${IMAGE_NAME}:${IMAGE_TAG}" |
  gzip > "${ARCHIVE_NAME}"

echo "Copying ${ARCHIVE_NAME} to ${SSH_TARGET}:${SSH_DIRECTORY}..."

scp -- "${ARCHIVE_NAME}" "${SSH_TARGET}:${SSH_DIRECTORY}"

echo "Done."
echo "Transferred: ${ARCHIVE_NAME}"
