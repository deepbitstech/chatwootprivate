#!/usr/bin/env bash
# On the instance, in the folder holding docker-compose.yaml, Caddyfile and .env.
# First install and every upgrade: set CHATWOOT_IMAGE in .env to the new tag, then run this.
# Migrations run before the new containers start; `db:chatwoot_prepare` also creates the schema on first run.
set -euo pipefail
cd "$(dirname "$0")"

IMAGE="$(grep -E '^CHATWOOT_IMAGE=' .env | cut -d= -f2-)"
[ -n "$IMAGE" ] || { echo "CHATWOOT_IMAGE is not set in .env" >&2; exit 1; }
# Our own image is in ECR and needs a login; upstream's community image on Docker Hub does not.
case "$IMAGE" in
  *.dkr.ecr.*.amazonaws.com/*)
    REGION="$(echo "$IMAGE" | cut -d. -f4)"
    aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${IMAGE%%/*}"
    ;;
esac

docker compose pull rails sidekiq
docker compose up -d redis
docker compose run --rm -e POSTGRES_STATEMENT_TIMEOUT=600s rails bundle exec rails db:chatwoot_prepare
docker compose up -d --remove-orphans
docker compose ps
