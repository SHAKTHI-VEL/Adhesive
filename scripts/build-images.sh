#!/usr/bin/env bash
# Builds linux/amd64 images and pushes them to ECR. Usage: build-images.sh [spark|airflow|dbt-gx ...]
# With no arguments, builds every image that has a Dockerfile under images/.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
region="${AWS_REGION:-ap-south-1}"
account="$(aws sts get-caller-identity --query Account --output text)"
registry="${account}.dkr.ecr.${region}.amazonaws.com"
tag="${IMAGE_TAG:-latest}"

aws ecr get-login-password --region "$region" | docker login --username AWS --password-stdin "$registry"

images=("$@")
if [ ${#images[@]} -eq 0 ]; then
  for dockerfile in "$root"/images/*/Dockerfile; do
    images+=("$(basename "$(dirname "$dockerfile")")")
  done
fi

for image in "${images[@]}"; do
  echo "==> building $image"
  docker buildx build --platform linux/amd64 \
    -f "$root/images/$image/Dockerfile" \
    -t "$registry/gop-$image:$tag" \
    --push "$root"
done
