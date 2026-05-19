#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=aws_lab_common.sh
source "$SCRIPT_DIR/aws_lab_common.sh"

usage() {
  cat <<'USAGE'
Usage: ./create_ec2.sh

Creates:
  - A new EC2 key pair saved as a local .pem file
  - A tagged Amazon Linux 2 EC2 instance

Environment variables:
  AWS_PROFILE            Optional AWS CLI profile.
  AWS_REGION             AWS region. Falls back to aws configure region.
  AMI_ID                 Optional AMI override. Defaults to latest Amazon Linux 2.
  INSTANCE_TYPE          Defaults to t2.micro.
  INSTANCE_NAME          Defaults to automation-lab-ec2.
  KEY_NAME               Defaults to automation-lab-key-<timestamp>.
  KEY_FILE               Defaults to ./<KEY_NAME>.pem.
  VPC_ID                 Defaults to the default VPC.
  SUBNET_ID              Defaults to a subnet in the selected VPC.
  SECURITY_GROUP_ID      Optional security group ID, for example from create_security_group.sh.
  PROJECT_TAG_KEY        Defaults to Project.
  PROJECT_TAG_VALUE      Defaults to AutomationLab.
USAGE
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

require_aws

REGION="$(get_region)"
VPC_ID="${VPC_ID:-$(get_default_vpc_id "$REGION")}"
SUBNET_ID="${SUBNET_ID:-$(get_default_subnet_id "$REGION" "$VPC_ID")}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t2.micro}"
INSTANCE_NAME="${INSTANCE_NAME:-${DEFAULT_NAME_PREFIX}-ec2}"
KEY_NAME="${KEY_NAME:-${DEFAULT_NAME_PREFIX}-key-$(timestamp_suffix)}"
KEY_FILE="${KEY_FILE:-$SCRIPT_DIR/${KEY_NAME}.pem}"

log "Using region: $REGION"
log "Using VPC: $VPC_ID"
log "Using subnet: $SUBNET_ID"

AMI_ID="${AMI_ID:-}"
if [ -z "$AMI_ID" ]; then
  log "Looking up latest Amazon Linux 2 AMI"
  AMI_ID="$(aws ssm get-parameter \
    --region "$REGION" \
    --name /aws/service/ami-amazon-linux-latest/amzn2-ami-hvm-x86_64-gp2 \
    --query Parameter.Value \
    --output text)"
fi

[ -n "$AMI_ID" ] && [ "$AMI_ID" != "None" ] || die "Could not determine an Amazon Linux 2 AMI ID."
[ ! -e "$KEY_FILE" ] || die "Key file already exists: $KEY_FILE"

log "Creating EC2 key pair: $KEY_NAME"
aws ec2 create-key-pair \
  --region "$REGION" \
  --key-name "$KEY_NAME" \
  --tag-specifications "ResourceType=key-pair,Tags=[{Key=$PROJECT_TAG_KEY,Value=$PROJECT_TAG_VALUE},{Key=Name,Value=$KEY_NAME}]" \
  --query KeyMaterial \
  --output text >"$KEY_FILE"
chmod 400 "$KEY_FILE"

RUN_ARGS=(
  aws ec2 run-instances
  --region "$REGION"
  --image-id "$AMI_ID"
  --instance-type "$INSTANCE_TYPE"
  --key-name "$KEY_NAME"
  --subnet-id "$SUBNET_ID"
  --associate-public-ip-address
  --count 1
  --tag-specifications
  "ResourceType=instance,Tags=[{Key=$PROJECT_TAG_KEY,Value=$PROJECT_TAG_VALUE},{Key=Name,Value=$INSTANCE_NAME}]"
  "ResourceType=volume,Tags=[{Key=$PROJECT_TAG_KEY,Value=$PROJECT_TAG_VALUE},{Key=Name,Value=$INSTANCE_NAME-root}]"
)

if [ -n "${SECURITY_GROUP_ID:-}" ]; then
  RUN_ARGS+=(--security-group-ids "$SECURITY_GROUP_ID")
fi

log "Launching EC2 instance from AMI $AMI_ID"
INSTANCE_ID="$("${RUN_ARGS[@]}" --query 'Instances[0].InstanceId' --output text)"

log "Waiting for instance to enter running state: $INSTANCE_ID"
aws ec2 wait instance-running --region "$REGION" --instance-ids "$INSTANCE_ID"

PUBLIC_IP="$(aws ec2 describe-instances \
  --region "$REGION" \
  --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].PublicIpAddress' \
  --output text)"

printf '\nEC2 instance created successfully.\n'
printf 'Instance ID: %s\n' "$INSTANCE_ID"
printf 'Public IP: %s\n' "$PUBLIC_IP"
printf 'Key file: %s\n' "$KEY_FILE"

if [ "$PUBLIC_IP" != "None" ] && [ -n "$PUBLIC_IP" ]; then
  printf '\nSSH example:\n'
  printf 'ssh -i "%s" ec2-user@%s\n' "$KEY_FILE" "$PUBLIC_IP"
fi
