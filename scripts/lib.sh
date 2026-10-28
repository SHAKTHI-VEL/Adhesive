#!/usr/bin/env bash
# Shared helpers, sourced by up.sh, smoke-test.sh, teardown.sh and cost-check.sh.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/gop-poc.kubeconfig}"
cluster_name="${CLUSTER_NAME:-gop-poc}"

step() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

confirm() {
  [ "${AUTO_APPROVE:-0}" = 1 ] && return 0
  read -r -p "$1 Proceed? [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]]
}

require_tools() {
  local tool
  for tool in "$@"; do command -v "$tool" >/dev/null || die "missing tool: $tool"; done
}

# Plans, asks, then applies one Terraform stage. Extra args (e.g. -target) go to plan and apply.
tf_apply() {
  local stage="$1"; shift
  step "terraform apply: $stage"
  terraform -chdir="$root/terraform/$stage" init -input=false >/dev/null
  # Helm chart downloads from GitHub release assets time out intermittently (see versions.md).
  local attempt
  for attempt in 1 2 3 4 5; do
    terraform -chdir="$root/terraform/$stage" plan -input=false -parallelism=2 -out=tfplan "$@" && break
    [ "$attempt" -lt 5 ] || die "plan failed for $stage after 5 attempts"
    warn "plan failed (attempt $attempt); retrying"
  done
  confirm "Apply $stage?" || die "skipped $stage"
  terraform -chdir="$root/terraform/$stage" apply -input=false tfplan
}

alb_dns() { terraform -chdir="$root/terraform/01-infra" output -raw alb_dns_name; }
