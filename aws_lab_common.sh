#!/usr/bin/env bash

set -Eeuo pipefail

PROJECT_TAG_KEY="${PROJECT_TAG_KEY:-Project}"
PROJECT_TAG_VALUE="${PROJECT_TAG_VALUE:-AutomationLab}"
DEFAULT_NAME_PREFIX="${DEFAULT_NAME_PREFIX:-automation-lab}"

log() {
  printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Required command '$1' was not found in PATH."
}

require_aws() {
  require_command aws
  aws sts get-caller-identity >/dev/null || die "AWS credentials are not configured or are not valid. Run 'aws configure' or set AWS_PROFILE."
}

get_region() {
  local region

  region="${AWS_REGION:-${AWS_DEFAULT_REGION:-}}"
  if [ -z "$region" ]; then
    region="$(aws configure get region 2>/dev/null || true)"
  fi

  [ -n "$region" ] || die "AWS region is not configured. Set AWS_REGION or run 'aws configure'."
  printf '%s\n' "$region"
}

get_account_id() {
  aws sts get-caller-identity --query Account --output text
}

get_default_vpc_id() {
  local region="$1"
  local vpc_id

  vpc_id="$(aws ec2 describe-vpcs \
    --region "$region" \
    --filters Name=isDefault,Values=true \
    --query 'Vpcs[0].VpcId' \
    --output text)"

  if [ -z "$vpc_id" ] || [ "$vpc_id" = "None" ]; then
    die "No default VPC found in region '$region'. Set VPC_ID to a VPC you can use."
  fi

  printf '%s\n' "$vpc_id"
}

get_default_subnet_id() {
  local region="$1"
  local vpc_id="$2"
  local subnet_id

  subnet_id="$(aws ec2 describe-subnets \
    --region "$region" \
    --filters "Name=vpc-id,Values=$vpc_id" Name=default-for-az,Values=true \
    --query 'Subnets[0].SubnetId' \
    --output text)"

  if [ -z "$subnet_id" ] || [ "$subnet_id" = "None" ]; then
    subnet_id="$(aws ec2 describe-subnets \
      --region "$region" \
      --filters "Name=vpc-id,Values=$vpc_id" \
      --query 'Subnets[0].SubnetId' \
      --output text)"
  fi

  if [ -z "$subnet_id" ] || [ "$subnet_id" = "None" ]; then
    die "No subnet found in VPC '$vpc_id'. Set SUBNET_ID to a subnet you can use."
  fi

  printf '%s\n' "$subnet_id"
}

timestamp_suffix() {
  printf '%s-%s\n' "$(date +%Y%m%d%H%M%S)" "$RANDOM"
}
