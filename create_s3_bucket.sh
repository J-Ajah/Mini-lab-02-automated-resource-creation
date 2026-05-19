#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=aws_lab_common.sh
source "$SCRIPT_DIR/aws_lab_common.sh"

usage() {
  cat <<'USAGE'
Usage: ./create_s3_bucket.sh

Creates:
  - A uniquely named S3 bucket
  - Bucket versioning
  - Public access blocking
  - A simple policy that denies non-TLS access
  - A sample welcome.txt upload

Environment variables:
  AWS_PROFILE          Optional AWS CLI profile.
  AWS_REGION           AWS region. Falls back to aws configure region.
  BUCKET_NAME          Optional bucket name. Defaults to a unique automation-lab name.
  SAMPLE_FILE          File to upload. Defaults to ./welcome.txt.
  PROJECT_TAG_KEY      Defaults to Project.
  PROJECT_TAG_VALUE    Defaults to AutomationLab.
USAGE
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

require_aws

REGION="$(get_region)"
ACCOUNT_ID="$(get_account_id)"
BUCKET_NAME="${BUCKET_NAME:-${DEFAULT_NAME_PREFIX}-${ACCOUNT_ID}-${REGION}-$(date +%Y%m%d%H%M%S)-$RANDOM}"
SAMPLE_FILE="${SAMPLE_FILE:-$SCRIPT_DIR/welcome.txt}"

if [[ ! "$BUCKET_NAME" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]; then
  die "Invalid S3 bucket name '$BUCKET_NAME'. Use lowercase letters, numbers, dots, and hyphens only."
fi

[ -f "$SAMPLE_FILE" ] || die "Sample file not found: $SAMPLE_FILE"

log "Using region: $REGION"
log "Creating S3 bucket: $BUCKET_NAME"

if [ "$REGION" = "us-east-1" ]; then
  aws s3api create-bucket \
    --region "$REGION" \
    --bucket "$BUCKET_NAME" >/dev/null
else
  aws s3api create-bucket \
    --region "$REGION" \
    --bucket "$BUCKET_NAME" \
    --create-bucket-configuration "LocationConstraint=$REGION" >/dev/null
fi

log "Tagging bucket"
aws s3api put-bucket-tagging \
  --region "$REGION" \
  --bucket "$BUCKET_NAME" \
  --tagging "TagSet=[{Key=$PROJECT_TAG_KEY,Value=$PROJECT_TAG_VALUE},{Key=Name,Value=$BUCKET_NAME}]"

log "Enabling versioning"
aws s3api put-bucket-versioning \
  --region "$REGION" \
  --bucket "$BUCKET_NAME" \
  --versioning-configuration Status=Enabled

log "Blocking public access"
aws s3api put-public-access-block \
  --region "$REGION" \
  --bucket "$BUCKET_NAME" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

POLICY_FILE="$(mktemp)"
trap 'rm -f "$POLICY_FILE"' EXIT

cat >"$POLICY_FILE" <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "DenyInsecureTransport",
      "Effect": "Deny",
      "Principal": "*",
      "Action": "s3:*",
      "Resource": [
        "arn:aws:s3:::$BUCKET_NAME",
        "arn:aws:s3:::$BUCKET_NAME/*"
      ],
      "Condition": {
        "Bool": {
          "aws:SecureTransport": "false"
        }
      }
    }
  ]
}
POLICY

log "Applying bucket policy"
aws s3api put-bucket-policy \
  --region "$REGION" \
  --bucket "$BUCKET_NAME" \
  --policy "file://$POLICY_FILE"

OBJECT_KEY="$(basename "$SAMPLE_FILE")"
log "Uploading $OBJECT_KEY"
aws s3api put-object \
  --region "$REGION" \
  --bucket "$BUCKET_NAME" \
  --key "$OBJECT_KEY" \
  --body "$SAMPLE_FILE" \
  --content-type text/plain \
  --server-side-encryption AES256 >/dev/null

printf '\nS3 bucket created successfully.\n'
printf 'Bucket: %s\n' "$BUCKET_NAME"
printf 'Uploaded object: s3://%s/%s\n' "$BUCKET_NAME" "$OBJECT_KEY"

printf '\nValidation commands:\n'
printf 'aws s3api get-bucket-versioning --bucket "%s"\n' "$BUCKET_NAME"
printf 'aws s3api get-bucket-policy --bucket "%s"\n' "$BUCKET_NAME"
