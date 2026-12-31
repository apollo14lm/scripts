#!/usr/bin/env bash

# Exit script if the command fails
set -euo pipefail

usage() {
  echo "Usage: $0 <command> [options]"
  echo "Commands: src | tag"
  echo ""
  echo "src requires BUCKET_PROJECT and SOURCE_FILE to be set."
  echo "Arguments after 'src' are forwarded to the downloaded project's build.sh."
}

[[ $# -eq 0 ]] && { usage; exit 0; }
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

ARG1="${1}"

case "$ARG1" in
  src)
    # Mask bucket name in GitHub Actions logs
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
      [[ -n "${BUCKET_PROJECT:-}" ]] && echo "::add-mask::${BUCKET_PROJECT}"
      [[ -n "${BUCKET_ARTIFACT:-}" ]] && echo "::add-mask::${BUCKET_ARTIFACT}"
    fi

    if [[ -z "${BUCKET_PROJECT:-}" || -z "${SOURCE_FILE:-}" ]]; then
      echo "Error: BUCKET_PROJECT and SOURCE_FILE environment variables must be set for 'src' command." >&2
      exit 1
    fi

    SOURCE_FILE="${SOURCE_FILE##*/}"
    case "$SOURCE_FILE" in
      *.tar.gz) SOURCE_DIR="${SOURCE_FILE%.tar.gz}" ;;
      *.zip) SOURCE_DIR="${SOURCE_FILE%.zip}" ;;
      *)
        echo "Error: SOURCE_FILE must end with .zip or .tar.gz: ${SOURCE_FILE}" >&2
        exit 1
        ;;
    esac
    if [[ -z "$SOURCE_DIR" || "$SOURCE_DIR" == *".."* || "$SOURCE_DIR" == /* ]]; then
      echo "Error: invalid SOURCE_FILE: ${SOURCE_FILE}" >&2
      exit 1
    fi

    export CODEBASE="${HOME}/codebase"
    mkdir -p "${CODEBASE}"
    echo "Codebase: ${CODEBASE}"
    echo "Workspace: ${GITHUB_WORKSPACE:-}"

    aws s3 cp "s3://${BUCKET_PROJECT}/build/${SOURCE_FILE}" "${CODEBASE}/"
    mkdir -p "${CODEBASE}/${SOURCE_DIR}"
    if [[ "$SOURCE_FILE" == *.tar.gz ]]; then
      tar -xzf "${CODEBASE}/${SOURCE_FILE}" -C "${CODEBASE}/${SOURCE_DIR}" --no-same-owner
    else
      unzip -qq "${CODEBASE}/${SOURCE_FILE}" -d "${CODEBASE}/${SOURCE_DIR}"
    fi

    cd "${CODEBASE}/${SOURCE_DIR}"
    ./build.sh "${@:2}"
  ;;
  tag)
    GIT_TAG="${2:-}"
    if [[ -z "$GIT_TAG" ]]; then
      git fetch --tags --force --quiet 2>/dev/null || true
      # check if the current commit already has a tag
      EXISTING_TAG=$(git describe --tags --exact-match 2>/dev/null || true)
      if [[ -n "$EXISTING_TAG" ]]; then
        GIT_TAG=$EXISTING_TAG
        echo "Using existing tag for current commit: $GIT_TAG"
      else
        # use current date and time in IST (Indian Standard Time)
        DATE_FMT=$(TZ='Asia/Kolkata' date '+%Y%m%d.%H%M%S')

        GIT_TAG="v${DATE_FMT}-lw"
      fi
    fi

    # Create tag if it doesn't already exist locally
    if [[ "$(git tag -l -- "$GIT_TAG")" != "$GIT_TAG" ]]; then
      git tag -- "$GIT_TAG"
    fi

    LOCAL_REV=$(git rev-parse "refs/tags/${GIT_TAG}")
    REMOTE_REV=$(git ls-remote --tags origin "refs/tags/${GIT_TAG}" | awk '{print $1}')
    if [[ -n "$REMOTE_REV" ]]; then
      if [[ "$LOCAL_REV" == "$REMOTE_REV" ]]; then
        echo "Tag already exists on remote: ${GIT_TAG}"
        exit 0
      fi
      echo "Error: tag ${GIT_TAG} already exists on remote at a different commit." >&2
      exit 1
    fi

    git push origin "refs/tags/${GIT_TAG}"
  ;;
  *)
    usage >&2
    exit 1
  ;;
esac
