#!/usr/bin/env bash
# Lists billable resources that survive teardown. Never deletes anything.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_tools aws jq

leftovers=0
report() { # report <title> <delete hint> <lines...>
  local title="$1" hint="$2"; shift 2
  [ -n "$*" ] || return 0
  leftovers=$((leftovers + 1))
  printf '\nLEFTOVER: %s\n%s\n  delete with: %s\n' "$title" "$*" "$hint"
}

account="$(aws sts get-caller-identity --query Account --output text)"
keep_prefix="gop-tfstate-${account}"

# The tagging API lags and keeps listing deleted EC2 resources for a while, so EC2-family resources
# are checked directly below instead. The Snowflake secret belongs to 04-snowflake, which teardown keeps.
step "tagged resources (project=glue-oss-poc)"
report "tagged resources" "inspect each ARN and delete it, or re-run teardown.sh" \
  "$(aws resourcegroupstaggingapi get-resources --tag-filters Key=project,Values=glue-oss-poc \
      --query 'ResourceTagMappingList[].ResourceARN' --output text | tr '\t' '\n' \
      | grep -v -e "$keep_prefix" -e ':budget/' -e ':secret:glue-oss-poc/snowflake' \
          -e ':ec2:' -e ':eks:.*podidentityassociation' || true)"

step "EC2 instances"
report "EC2 instances" "aws ec2 terminate-instances --instance-ids <id>" \
  "$(aws ec2 describe-instances \
      --filters 'Name=instance-state-name,Values=pending,running,stopping,stopped' \
      --query 'Reservations[].Instances[?Tags[?Key==`karpenter.sh/nodepool` || (Key==`project` && Value==`glue-oss-poc`)]].[InstanceId,State.Name]' \
      --output text)"

step "EBS volumes"
report "EBS volumes (available)" "aws ec2 delete-volume --volume-id <id>" \
  "$(aws ec2 describe-volumes --filters Name=status,Values=available \
      --query 'Volumes[?Tags[?Key==`kubernetes.io/created-for/pvc/name` || (Key==`project` && Value==`glue-oss-poc`)]].[VolumeId,Size]' \
      --output text)"

step "NAT gateways, EIPs, load balancers, EKS"
report "NAT gateways" "aws ec2 delete-nat-gateway --nat-gateway-id <id>" \
  "$(aws ec2 describe-nat-gateways --filter 'Name=state,Values=pending,available,deleting' \
      --query 'NatGateways[].[NatGatewayId,State]' --output text)"
report "unattached Elastic IPs" "aws ec2 release-address --allocation-id <id>" \
  "$(aws ec2 describe-addresses --query 'Addresses[?AssociationId==`null`].[AllocationId,PublicIp]' --output text)"
report "load balancers" "aws elbv2 delete-load-balancer --load-balancer-arn <arn>" \
  "$(aws elbv2 describe-load-balancers --query 'LoadBalancers[?starts_with(LoadBalancerName, `gop-`) || starts_with(LoadBalancerName, `k8s-`)].[LoadBalancerName,LoadBalancerArn]' --output text)"
report "EKS clusters" "aws eks delete-cluster --name <name>" \
  "$(aws eks list-clusters --query 'clusters[]' --output text | tr '\t' '\n')"

step "ENIs in the project VPC (these block VPC deletion)"
vpc_id="$(aws ec2 describe-vpcs --filters Name=tag:project,Values=glue-oss-poc --query 'Vpcs[0].VpcId' --output text)"
if [ "$vpc_id" != None ]; then
  report "ENIs in $vpc_id" "aws ec2 delete-network-interface --network-interface-id <id>" \
    "$(aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=$vpc_id" \
        --query 'NetworkInterfaces[].[NetworkInterfaceId,Description,Status]' --output text)"
fi

step "Snowflake"
echo "Check the warehouse is suspended: SHOW WAREHOUSES LIKE 'GLUE_POC_WH'; (teardown.sh suspends it)"

if [ "$leftovers" -eq 0 ]; then
  echo "✅ Nothing billable left"
else
  echo; echo "$leftovers category(ies) still billable." >&2
  exit 1
fi
