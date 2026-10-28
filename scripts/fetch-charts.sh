#!/usr/bin/env bash
# Downloads every pinned Helm chart into charts/ so Terraform never fetches from the network
# (GitHub release assets time out intermittently). Terraform references charts/<name>-<version>.tgz,
# so the versions below must match those in terraform/02-platform and terraform/03-data.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_tools helm

charts_dir="$root/charts"
mkdir -p "$charts_dir"

# name | repository | version
charts=(
  "karpenter|oci://public.ecr.aws/karpenter/karpenter|1.15.0"
  "aws-load-balancer-controller|https://aws.github.io/eks-charts|3.6.0"
  "external-secrets|https://charts.external-secrets.io|2.13.0"
  "cloudnative-pg|https://cloudnative-pg.github.io/charts|0.29.1"
  "strimzi-kafka-operator|oci://quay.io/strimzi-helm/strimzi-kafka-operator|1.3.0"
  "spark-operator|https://kubeflow.github.io/spark-operator|2.5.2"
  "eck-operator|https://helm.elastic.co|3.5.0"
  "kube-prometheus-stack|https://prometheus-community.github.io/helm-charts|92.10.1"
  "fluent-bit|https://fluent.github.io/helm-charts|0.58.3"
  "prometheus-elasticsearch-exporter|https://prometheus-community.github.io/helm-charts|7.4.0"
  "airflow|https://airflow.apache.org|1.22.0"
  "openmetadata|https://helm.open-metadata.org|2.0.5"
)

for entry in "${charts[@]}"; do
  IFS='|' read -r name repository version <<<"$entry"
  archive="$charts_dir/$name-$version.tgz"
  [ -s "$archive" ] && { echo "have $name $version"; continue; }
  for attempt in 1 2 3 4 5 6; do
    echo "pulling $name $version (attempt $attempt)"
    if [[ "$repository" == oci://* ]]; then
      helm pull "$repository" --version "$version" --destination "$charts_dir" && break
    else
      helm pull "$name" --repo "$repository" --version "$version" --destination "$charts_dir" && break
    fi
    [ "$attempt" -lt 6 ] || die "could not download $name $version"
    sleep 5
  done
done
