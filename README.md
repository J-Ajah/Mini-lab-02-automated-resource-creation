# AWS CLI Automation Lab

This project contains Bash scripts that create and clean up a small AWS lab environment with EC2, security groups, and S3.

All created AWS resources are tagged:

```text
Project=AutomationLab
```

The cleanup script uses that tag to avoid touching unrelated resources.

## Prerequisites

Install AWS CLI v2, then configure credentials and a default region:

```bash
aws configure
aws sts get-caller-identity
aws configure list
```

Use an IAM user or role with least-privilege permissions for this lab. Do not hardcode access keys in these scripts. Prefer `AWS_PROFILE` or temporary credentials from AWS IAM Identity Center/SSO.

Minimum permissions needed include:

- `sts:GetCallerIdentity`
- EC2 permissions for describing VPCs/subnets/security groups/instances, creating/deleting key pairs, creating/deleting security groups, authorizing ingress, running instances, terminating instances, and tagging resources
- `ssm:GetParameter` to look up the latest Amazon Linux 2 AMI
- S3 permissions for creating buckets, tagging buckets, enabling versioning, setting public access block, setting bucket policy, uploading/listing/deleting objects, and deleting buckets

## Files

- `create_security_group.sh`: creates `devops-sg`, opens SSH and HTTP, then prints the security group ID and rules
- `create_ec2.sh`: creates a key pair and launches a tagged Amazon Linux 2 EC2 instance
- `create_s3_bucket.sh`: creates a unique bucket, enables versioning, applies a TLS-only policy, and uploads `welcome.txt`
- `cleanup_resources.sh`: deletes tagged lab resources
- `aws_lab_common.sh`: shared helper functions used by the scripts
- `welcome.txt`: sample S3 upload file

## Recommended Run Order

Make the scripts executable:

```bash
chmod +x *.sh
```

Create the security group:

```bash
./create_security_group.sh
```

For better SSH security, restrict SSH to your IP instead of opening port 22 to the world:

```bash
SSH_CIDR="203.0.113.10/32" ./create_security_group.sh
```

Launch EC2 with the security group ID printed by the previous script:

```bash
SECURITY_GROUP_ID="sg-xxxxxxxxxxxxxxxxx" ./create_ec2.sh
```

Create the S3 bucket:

```bash
./create_s3_bucket.sh
```

## Useful Parameters

These scripts are controlled with environment variables:

```bash
AWS_PROFILE=dev-account AWS_REGION=us-east-1 ./create_security_group.sh
INSTANCE_TYPE=t2.micro SECURITY_GROUP_ID=sg-xxxxxxxxxxxxxxxxx ./create_ec2.sh
BUCKET_NAME=my-unique-lab-bucket-12345 ./create_s3_bucket.sh
```

Common variables:

- `AWS_PROFILE`: AWS CLI profile to use
- `AWS_REGION`: AWS region to use
- `PROJECT_TAG_KEY`: default `Project`
- `PROJECT_TAG_VALUE`: default `AutomationLab`

EC2-specific variables:

- `AMI_ID`: override the latest Amazon Linux 2 AMI lookup
- `INSTANCE_TYPE`: default `t2.micro`
- `KEY_NAME`: custom EC2 key pair name
- `KEY_FILE`: custom local PEM output path
- `VPC_ID`: custom VPC
- `SUBNET_ID`: custom subnet
- `SECURITY_GROUP_ID`: security group to attach

## Validation Commands

Verify your identity and region:

```bash
aws sts get-caller-identity
aws configure list
```

List created EC2 instances:

```bash
aws ec2 describe-instances \
  --filters "Name=tag:Project,Values=AutomationLab" \
  --query "Reservations[].Instances[].{ID:InstanceId,State:State.Name,PublicIP:PublicIpAddress}" \
  --output table
```

List created security groups:

```bash
aws ec2 describe-security-groups \
  --filters "Name=tag:Project,Values=AutomationLab" \
  --output table
```

Check S3 versioning:

```bash
aws s3api get-bucket-versioning --bucket "your-created-bucket-name"
```

## Cleanup

Run cleanup when finished:

```bash
./cleanup_resources.sh
```

For non-interactive cleanup:

```bash
./cleanup_resources.sh --yes
```

The cleanup script deletes tagged EC2 instances, security groups, key pairs, and S3 buckets. It intentionally does not delete local `.pem` files because those are local files, not AWS resources.

## Screenshot Checklist

Capture screenshots after these commands run successfully:

1. `aws sts get-caller-identity`
2. `aws configure list`
3. `./create_security_group.sh`
4. `SECURITY_GROUP_ID="sg-..." ./create_ec2.sh`
5. `./create_s3_bucket.sh`
6. `./cleanup_resources.sh --yes`
