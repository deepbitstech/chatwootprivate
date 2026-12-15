#!/usr/bin/env bash
# Builds DrBinary's Chatwoot image (community edition) from this fork and pushes it to ECR.
#
#   deployment/drbinary/build.sh <git ref> <ecr repository uri> [--no-push]
#   deployment/drbinary/build.sh v4.19.1 123456789012.dkr.ecr.us-west-2.amazonaws.com/chatwoot
#
# The same steps as upstream's own community build (.github/workflows/publish_foss_docker.yml):
# delete enterprise/ and spec/enterprise, set CW_EDITION=ce, build docker/Dockerfile. The build runs
# on a fresh clone of <git ref>, so nothing uncommitted and no enterprise code can reach the image.
set -euo pipefail

REF="${1:?git ref to build (a release tag, not develop)}"
REPO_URI="${2:?ECR repository URI}"
PUSH=1; [ "${3:-}" = "--no-push" ] && PUSH=0

ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
SHA="$(git -C "$ROOT" rev-parse --short=12 "$REF^{commit}")"
TAG="${REPO_URI}:$(echo "$REF" | tr '/' '-')-ce-${SHA}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --no-hardlinks "$ROOT" "$WORK/src"
git -C "$WORK/src" checkout --quiet --detach "$SHA"

cd "$WORK/src"
rm -rf enterprise spec/enterprise
printf '\nENV CW_EDITION="ce"\n' >> docker/Dockerfile
[ ! -e enterprise ] || { echo "enterprise/ is still present" >&2; exit 1; }

# The instance is x86_64; say so, or a build on an Apple laptop makes an arm64 image.
docker build --platform linux/amd64 -f docker/Dockerfile -t "$TAG" .

if [ "$PUSH" = 1 ]; then
  REGION="$(echo "$REPO_URI" | cut -d. -f4)"
  aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${REPO_URI%%/*}"
  docker push "$TAG"
fi
echo "$TAG"
