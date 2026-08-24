#!/bin/bash
# Project 2: Cleanup Script

set -euo pipefail

echo "🧹 Starting cleanup..."

# Read instance info
if [ ! -f instance-info.txt ]; then
    echo "Error: instance-info.txt was not found; refusing to guess which resources to delete." >&2
    exit 1
fi

INSTANCE_ID=$(awk -F': ' '/^Instance ID:/ {print $2}' instance-info.txt)
SG_ID=$(awk -F': ' '/^Security Group:/ {print $2}' instance-info.txt)
REGION=$(awk -F': ' '/^Region:/ {print $2}' instance-info.txt)
REGION=${REGION:-${AWS_REGION:-us-east-1}}

# Terminate instance
if [ -n "$INSTANCE_ID" ]; then
    echo "Terminating instance $INSTANCE_ID..."
    aws ec2 terminate-instances --region "$REGION" --instance-ids "$INSTANCE_ID"
    aws ec2 wait instance-terminated --region "$REGION" --instance-ids "$INSTANCE_ID"
    echo "✓ Instance terminated"
fi

# Delete security group
if [ -n "$SG_ID" ]; then
    echo "Deleting security group..."
    sleep 10
    aws ec2 delete-security-group --region "$REGION" --group-id "$SG_ID" 2>/dev/null || echo "Security group already deleted"
    echo "✓ Security group deleted"
fi

# Delete key pair
echo "Deleting key pair..."
aws ec2 delete-key-pair --region "$REGION" --key-name project2-key 2>/dev/null || true
rm -f project2-key.pem
echo "✓ Key pair deleted"

# Delete IAM resources
echo "Deleting IAM resources..."
aws iam remove-role-from-instance-profile \
  --instance-profile-name Project2-EC2-Profile \
  --role-name Project2-EC2-Role 2>/dev/null || true
aws iam delete-instance-profile --instance-profile-name Project2-EC2-Profile 2>/dev/null || true
aws iam detach-role-policy \
  --role-name Project2-EC2-Role \
  --policy-arn arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy 2>/dev/null || true
aws iam detach-role-policy \
  --role-name Project2-EC2-Role \
  --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore 2>/dev/null || true
aws iam delete-role --role-name Project2-EC2-Role 2>/dev/null || true
echo "✓ IAM resources deleted"

# Clean up local files
rm -f ec2-trust-policy.json instance-info.txt

echo ""
echo "✅ Cleanup complete!"
