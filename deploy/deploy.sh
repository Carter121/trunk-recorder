#!/usr/bin/env bash

set -euo pipefail
umask 077

root=$1
release=$2
action=$3
project=trunk-recorder
image_tag=trunk-recorder-custom:latest
candidate="$root/releases/$release/docker-compose.yml"
rollback_reference="$root/rollback/$release"

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

compose() {
  docker compose --project-name "$project" --file "$1" "${@:2}"
}

confirm() {
  [[ -t 0 ]] || fail 'Run this command in an interactive terminal (use ssh -t for a remote command).'
  local answer
  read -r -p "$1 [y/N] " answer
  [[ $answer == y || $answer == Y ]]
}

matches_image() {
  local actual=$1 expected
  shift
  for expected in "$@"; do
    if [[ $actual == "$expected" ]]; then
      return 0
    fi
  done
  return 1
}

recreate() {
  local config=$1 actual running
  shift
  compose "$config" up -d --no-build --pull never --force-recreate "$project" &&
    read -r actual running < <(docker inspect --type container --format '{{.Image}} {{.State.Running}}' "$project") &&
    [[ $running == true ]] && matches_image "$actual" "$@"
}

if [[ $action != --check ]]; then
  exec 9>"$root/.deploy.lock"
  flock -n 9 || fail 'Another deployment is in progress.'
fi

if [[ $action == --rollback ]]; then
  [[ -f $rollback_reference ]] || fail "No rollback recorded for release $release."
  read -r backup < "$rollback_reference"
  read -r previous_image < "$backup/image-id"
  [[ $(docker image inspect --format '{{.Id}}' "$previous_image") == "$previous_image" ]] ||
    fail 'The rollback image is missing.'
  compose "$backup/compose.yaml" config --quiet
  printf 'Release %s rollback image: %s\n' "$release" "$previous_image"
  confirm 'Restore the saved Compose configuration and recreate Trunk Recorder?' || exit 0
  docker image tag "$previous_image" "$image_tag"
  recreate "$backup/compose.yaml" "$previous_image" || fail 'Rollback did not start the expected image.'
else
  mapfile -t expected_images < image-id
  if (( ${#expected_images[@]} == 0 )) || grep -qEv '^sha256:[0-9a-f]{64}$' image-id; then
    fail 'Invalid release image IDs.'
  fi
  [[ $(compose "$candidate" config --services) == "$project" ]] ||
    fail 'Expected exactly one Compose service named trunk-recorder.'
  [[ $(compose "$candidate" config --images) == "$image_tag" ]] ||
    fail "Expected the Compose image to be $image_tag."

  label='{{ index .Config.Labels "com.docker.compose.project" }}'
  [[ $(docker inspect --type container --format "$label" "$project") == "$project" ]] ||
    fail 'The existing Trunk Recorder container belongs to a different Compose project.'
  label='{{ index .Config.Labels "com.docker.compose.project.config_files" }}'
  current_compose=$(docker inspect --type container --format "$label" "$project")
  [[ -f $current_compose ]] || fail 'Could not find the current Compose file for rollback.'
  label='{{ index .Config.Labels "com.docker.compose.config-hash" }}'
  running_hash=$(docker inspect --type container --format "$label" "$project")
  [[ $(compose "$current_compose" config --hash "$project") == "$project $running_hash" ]] ||
    fail 'The current Compose file differs from the running container. Resolve that before deploying.'

  previous_image=$(docker inspect --type container --format '{{.Image}}' "$project")
  current_config=$(compose "$current_compose" config)
  next_config=$(compose "$candidate" config)
  printf 'Current image: %s\nRelease image config: %s\n' "$previous_image" "${expected_images[0]}"
  diff -u --label 'Current Compose' --label 'Release Compose' \
    <(printf '%s\n' "$current_config") <(printf '%s\n' "$next_config") ||
    [[ $? == 1 ]] || fail 'Could not compare the Compose configurations.'

  if [[ $action == --check ]]; then
    exit 0
  fi
  confirm 'Load the release and recreate Trunk Recorder?' || exit 0

  mkdir -p -- "$root/rollback"
  backup=$(mktemp -d -- "$root/rollback/$release.XXXXXXXX")
  printf '%s\n' "$current_config" > "$backup/compose.yaml"
  printf '%s\n' "$previous_image" > "$backup/image-id"
  compose "$backup/compose.yaml" config --quiet
  docker image tag "$previous_image" "trunk-recorder-custom:rollback-${previous_image#sha256:}"
  printf '%s\n' "$backup" > "$backup/reference"
  mv -T -- "$backup/reference" "$rollback_reference"

  if ! docker image load --input image.tar.gz ||
    ! matches_image "$(docker image inspect --format '{{.Id}}' "$image_tag")" "${expected_images[@]}"; then
    docker image tag "$previous_image" "$image_tag"
    fail 'Release image could not be loaded and verified. The container was not recreated.'
  fi
  if ! recreate "$candidate" "${expected_images[@]}"; then
    printf 'Deployment did not start the expected image. To roll back, run:\n  %q %q --rollback\n' \
      "$root/deploy" "$release" >&2
    exit 1
  fi
fi

docker ps --filter "name=^/$project$"
docker logs --tail 25 "$project"
