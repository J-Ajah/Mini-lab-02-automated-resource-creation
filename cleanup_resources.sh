#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=aws_lab_common.sh
source "$SCRIPT_DIR/aws_lab_common.sh"

usage() {
  cat <<'USAGE'
Usage: ./cleanup_resources.sh [--yes]

Deletes AWS resources tagged Project=AutomationLab by default:
  - EC2 instances in the configured region
  - Security groups in the configured region
  - EC2 key pairs in the configured region
  - S3 buckets with the matching tag

Environment variables:
  AWS_PROFILE          Optional AWS CLI profile.
  AWS_REGION           AWS region. Falls back to aws configure region.
  PROJECT_TAG_KEY      Defaults to Project.
  PROJECT_TAG_VALUE    Defaults to AutomationLab.

Options:
  -y, --yes            Skip confirmation prompt.
USAGE
}

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    -y|--yes)
      ASSUME_YES=1
      ;;
    *)
      die "Unknown argument: $arg"
      ;;
  esac
done

require_aws

REGION="$(get_region)"

confirm_cleanup() {
  local answer

  if [ "$ASSUME_YES" -eq 1 ]; then
    return
  fi

  printf 'This will delete AWS resources tagged %s=%s in region %s. Continue? [y/N] ' "$PROJECT_TAG_KEY" "$PROJECT_TAG_VALUE" "$REGION"
  read -r answer
  case "$answer" in
    y|Y|yes|YES)
      ;;
    *)
      die "Cleanup cancelled."
      ;;
  esac
}

delete_instances() {
  local instance_ids

  instance_ids="$(aws ec2 describe-instances \
    --region "$REGION" \
    --filters "Name=tag:$PROJECT_TAG_KEY,Values=$PROJECT_TAG_VALUE" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' \
    --output text)"

  if [ -z "$instance_ids" ]; then
    log "No tagged EC2 instances found."
    return
  fi

  log "Terminating EC2 instances: $instance_ids"
  aws ec2 terminate-instances --region "$REGION" --instance-ids $instance_ids >/dev/null
  aws ec2 wait instance-terminated --region "$REGION" --instance-ids $instance_ids
}

delete_security_groups() {
  local group_ids
  local group_id

  group_ids="$(aws ec2 describe-security-groups \
    --region "$REGION" \
    --filters "Name=tag:$PROJECT_TAG_KEY,Values=$PROJECT_TAG_VALUE" \
    --query 'SecurityGroups[].GroupId' \
    --output text)"

  if [ -z "$group_ids" ]; then
    log "No tagged security groups found."
    return
  fi

  for group_id in $group_ids; do
    log "Deleting security group: $group_id"
    if ! aws ec2 delete-security-group --region "$REGION" --group-id "$group_id"; then
      log "Could not delete security group $group_id. It may still be attached to another resource."
    fi
  done
}

delete_key_pairs() {
  local key_names
  local key_name

  key_names="$(aws ec2 describe-key-pairs \
    --region "$REGION" \
    --filters "Name=tag:$PROJECT_TAG_KEY,Values=$PROJECT_TAG_VALUE" \
    --query 'KeyPairs[].KeyName' \
    --output text 2>/dev/null || true)"

  if [ -z "$key_names" ]; then
    log "No tagged EC2 key pairs found."
    return
  fi

  for key_name in $key_names; do
    log "Deleting key pair: $key_name"
    aws ec2 delete-key-pair --region "$REGION" --key-name "$key_name"
  done
}

bucket_region() {
  local bucket="$1"
  local location

  location="$(aws s3api get-bucket-location \
    --bucket "$bucket" \
    --query LocationConstraint \
    --output text 2>/dev/null || true)"

  case "$location" in
    ""|None|null)
      printf 'us-east-1\n'
      ;;
    EU)
      printf 'eu-west-1\n'
      ;;
    *)
      printf '%s\n' "$location"
      ;;
  esac
}

bucket_has_project_tag() {
  local bucket="$1"
  local region="$2"
  local count

  count="$(aws s3api get-bucket-tagging \
    --region "$region" \
    --bucket "$bucket" \
    --query "length(TagSet[?Key=='${PROJECT_TAG_KEY}' && Value=='${PROJECT_TAG_VALUE}'])" \
    --output text 2>/dev/null || true)"

  [ "${count:-0}" != "0" ] && [ "${count:-0}" != "None" ]
}

delete_versioned_items() {
  local bucket="$1"
  local region="$2"
  local item_type="$3"
  local count
  local delete_file

  while true; do
    count="$(aws s3api list-object-versions \
      --region "$region" \
      --bucket "$bucket" \
      --max-items 1000 \
      --query "length(${item_type} || \`[]\`)" \
      --output text 2>/dev/null || true)"

    if [ -z "$count" ] || [ "$count" = "None" ] || [ "$count" = "0" ]; then
      break
    fi

    delete_file="$(mktemp)"
    aws s3api list-object-versions \
      --region "$region" \
      --bucket "$bucket" \
      --max-items 1000 \
      --query "{Objects: ${item_type}[].{Key:Key,VersionId:VersionId}, Quiet: \`true\`}" \
      --output json >"$delete_file"

    aws s3api delete-objects \
      --region "$region" \
      --bucket "$bucket" \
      --delete "file://$delete_file" >/dev/null

    rm -f "$delete_file"
  done
}

empty_and_delete_bucket() {
  local bucket="$1"
  local region="$2"

  log "Emptying S3 bucket: $bucket"
  aws s3 rm "s3://$bucket" --recursive --region "$region" >/dev/null 2>&1 || true
  delete_versioned_items "$bucket" "$region" Versions
  delete_versioned_items "$bucket" "$region" DeleteMarkers

  log "Deleting S3 bucket: $bucket"
  aws s3api delete-bucket --region "$region" --bucket "$bucket"
}

delete_s3_buckets() {
  local buckets
  local bucket
  local region
  local found=0

  buckets="$(aws s3api list-buckets --query 'Buckets[].Name' --output text)"

  if [ -z "$buckets" ]; then
    log "No S3 buckets found."
    return
  fi

  for bucket in $buckets; do
    region="$(bucket_region "$bucket")"
    if bucket_has_project_tag "$bucket" "$region"; then
      found=1
      empty_and_delete_bucket "$bucket" "$region"
    fi
  done

  if [ "$found" -eq 0 ]; then
    log "No tagged S3 buckets found."
  fi
}

confirm_cleanup
delete_instances
delete_security_groups
delete_key_pairs
delete_s3_buckets

printf '\nCleanup completed for resources tagged %s=%s.\n' "$PROJECT_TAG_KEY" "$PROJECT_TAG_VALUE"
