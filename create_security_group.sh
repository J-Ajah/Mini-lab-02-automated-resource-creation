#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=aws_lab_common.sh
source "$SCRIPT_DIR/aws_lab_common.sh"

usage() {
  cat <<'USAGE'
Usage: ./create_security_group.sh

Creates or reuses a tagged security group and opens:
  - TCP/22 for SSH
  - TCP/80 for HTTP

Environment variables:
  AWS_PROFILE                  Optional AWS CLI profile.
  AWS_REGION                   AWS region. Falls back to aws configure region.
  VPC_ID                       VPC to create the security group in. Defaults to the default VPC.
  SECURITY_GROUP_NAME          Defaults to devops-sg.
  SECURITY_GROUP_DESCRIPTION   Defaults to "DevOps automation lab security group".
  SSH_CIDR                     Defaults to 0.0.0.0/0. Prefer your-ip/32 for real use.
  HTTP_CIDR                    Defaults to 0.0.0.0/0.
  PROJECT_TAG_KEY              Defaults to Project.
  PROJECT_TAG_VALUE            Defaults to AutomationLab.
USAGE
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

require_aws

REGION="$(get_region)"
VPC_ID="${VPC_ID:-$(get_default_vpc_id "$REGION")}"
SECURITY_GROUP_NAME="${SECURITY_GROUP_NAME:-devops-sg}"
SECURITY_GROUP_DESCRIPTION="${SECURITY_GROUP_DESCRIPTION:-DevOps automation lab security group}"
SSH_CIDR="${SSH_CIDR:-0.0.0.0/0}"
HTTP_CIDR="${HTTP_CIDR:-0.0.0.0/0}"

log "Using region: $REGION"
log "Using VPC: $VPC_ID"

EXISTING_GROUP_ID="$(aws ec2 describe-security-groups \
  --region "$REGION" \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=group-name,Values=$SECURITY_GROUP_NAME" \
  --query 'SecurityGroups[0].GroupId' \
  --output text 2>/dev/null || true)"

if [ -n "$EXISTING_GROUP_ID" ] && [ "$EXISTING_GROUP_ID" != "None" ]; then
  EXISTING_PROJECT_TAG="$(aws ec2 describe-security-groups \
    --region "$REGION" \
    --group-ids "$EXISTING_GROUP_ID" \
    --query "SecurityGroups[0].Tags[?Key=='${PROJECT_TAG_KEY}'].Value | [0]" \
    --output text)"

  if [ "$EXISTING_PROJECT_TAG" != "$PROJECT_TAG_VALUE" ]; then
    die "Security group '$SECURITY_GROUP_NAME' already exists but is not tagged ${PROJECT_TAG_KEY}=${PROJECT_TAG_VALUE}. Choose another SECURITY_GROUP_NAME."
  fi

  SECURITY_GROUP_ID="$EXISTING_GROUP_ID"
  log "Reusing tagged security group: $SECURITY_GROUP_ID"
else
  log "Creating security group: $SECURITY_GROUP_NAME"
  SECURITY_GROUP_ID="$(aws ec2 create-security-group \
    --region "$REGION" \
    --group-name "$SECURITY_GROUP_NAME" \
    --description "$SECURITY_GROUP_DESCRIPTION" \
    --vpc-id "$VPC_ID" \
    --tag-specifications "ResourceType=security-group,Tags=[{Key=$PROJECT_TAG_KEY,Value=$PROJECT_TAG_VALUE},{Key=Name,Value=$SECURITY_GROUP_NAME}]" \
    --query GroupId \
    --output text)"
fi

authorize_ingress() {
  local port="$1"
  local cidr="$2"
  local label="$3"
  local output

  if output="$(aws ec2 authorize-security-group-ingress \
    --region "$REGION" \
    --group-id "$SECURITY_GROUP_ID" \
    --protocol tcp \
    --port "$port" \
    --cidr "$cidr" 2>&1)"; then
    log "Added $label rule: tcp/$port from $cidr"
    return
  fi

  case "$output" in
    *InvalidPermission.Duplicate*)
      log "$label rule already exists: tcp/$port from $cidr"
      ;;
    *)
      printf '%s\n' "$output" >&2
      return 1
      ;;
  esac
}

authorize_ingress 22 "$SSH_CIDR" "SSH"
authorize_ingress 80 "$HTTP_CIDR" "HTTP"

printf '\nSecurity group created/configured successfully.\n'
printf 'Security Group ID: %s\n\n' "$SECURITY_GROUP_ID"

aws ec2 describe-security-groups \
  --region "$REGION" \
  --group-ids "$SECURITY_GROUP_ID" \
  --query 'SecurityGroups[0].{GroupId:GroupId,GroupName:GroupName,VpcId:VpcId,IngressRules:IpPermissions}' \
  --output table

printf '\nUse this when creating EC2 instances:\n'
printf 'SECURITY_GROUP_ID=%s ./create_ec2.sh\n' "$SECURITY_GROUP_ID"
