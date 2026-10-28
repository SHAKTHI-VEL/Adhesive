#!/usr/bin/env bash
# Downloads pinned community dashboards from grafana.com and points them at the stack's
# Prometheus datasource (uid "prometheus"). Pins are recorded in versions.md.
set -euo pipefail

out="$(cd "$(dirname "$0")/.." && pwd)/k8s/dashboards"
mkdir -p "$out"

fetch() {
  local id="$1" revision="$2" name="$3"
  curl -fsSL "https://grafana.com/api/dashboards/${id}/revisions/${revision}/download" \
    | sed -e 's/\${DS_PROMETHEUS}/prometheus/g' -e 's/\${DS_[A-Z_]*}/prometheus/g' \
    > "$out/${name}.json"
}

fetch 20398 2 karpenter
fetch 20417 4 cloudnativepg
fetch 14191 1 elasticsearch
fetch 7589 5 kafka-exporter
