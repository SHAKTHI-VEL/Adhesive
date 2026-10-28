#!/usr/bin/env bash
# Loads the sample dataset into MySQL and Postgres by running the seed Job.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/gop-poc.kubeconfig}"

kubectl -n sources delete job seed-data --ignore-not-found
kubectl apply -f "$root/k8s/manifests/sources/seed-job.yaml"
kubectl -n sources wait --for=condition=complete job/seed-data --timeout=600s
kubectl -n sources logs job/seed-data
