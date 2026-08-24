#!/usr/bin/env bash
# Project 2: Linux Server Setup on EC2
# Automated deployment script for the Ubuntu/Flask configuration in user-data.sh.

set -euo pipefail

KEY_NAME="project2-key"
INSTANCE_TYPE="t2.micro"
REGION="${AWS_REGION:-us-east-1}"
ROLE_NAME="Project2-EC2-Role"
PROFILE_NAME="Project2-EC2-Profile"
SG_NAME="project2-web-server-sg"

GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "Error: $1 is required but not installed." >&2
        exit 1
    }
}

require_command aws
require_command curl

echo "🚀 Starting EC2 Linux Server Setup in ${REGION}..."

echo -e "${BLUE}Step 1: Creating IAM role...${NC}"
aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1 || \
    aws iam create-role --role-name "$ROLE_NAME" --assume-role-policy-document \
        '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null

for policy in CloudWatchAgentServerPolicy AmazonSSMManagedInstanceCore; do
    aws iam attach-role-policy --role-name "$ROLE_NAME" \
        --policy-arn "arn:aws:iam::aws:policy/${policy}"
done
aws iam get-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null 2>&1 || \
    aws iam create-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null
aws iam add-role-to-instance-profile --instance-profile-name "$PROFILE_NAME" \
    --role-name "$ROLE_NAME" 2>/dev/null || true

echo -e "${BLUE}Step 2: Creating key pair...${NC}"
if [[ -f "${KEY_NAME}.pem" ]]; then
    echo "Using existing local key: ${KEY_NAME}.pem"
elif aws ec2 describe-key-pairs --region "$REGION" --key-names "$KEY_NAME" >/dev/null 2>&1; then
    echo "Error: key pair ${KEY_NAME} already exists in AWS but ${KEY_NAME}.pem is not local." >&2
    echo "AWS cannot retrieve an existing private key. Use another key name or restore the PEM file." >&2
    exit 1
else
    aws ec2 create-key-pair --region "$REGION" --key-name "$KEY_NAME" \
        --query 'KeyMaterial' --output text > "${KEY_NAME}.pem"
    chmod 400 "${KEY_NAME}.pem"
fi

echo -e "${BLUE}Step 3: Creating security group...${NC}"
VPC_ID=$(aws ec2 describe-vpcs --region "$REGION" --filters 'Name=isDefault,Values=true' \
    --query 'Vpcs[0].VpcId' --output text)
SG_ID=$(aws ec2 describe-security-groups --region "$REGION" \
    --filters "Name=group-name,Values=${SG_NAME}" "Name=vpc-id,Values=${VPC_ID}" \
    --query 'SecurityGroups[0].GroupId' --output text)
if [[ "$SG_ID" == "None" ]]; then
    SG_ID=$(aws ec2 create-security-group --region "$REGION" --group-name "$SG_NAME" \
        --description 'Security group for Project 2 EC2 web server' --vpc-id "$VPC_ID" \
        --query 'GroupId' --output text)
fi

MY_IP=$(curl --fail --silent --show-error https://checkip.amazonaws.com | tr -d '\n')
for rule in "22:${MY_IP}/32" "80:0.0.0.0/0" "443:0.0.0.0/0"; do
    port=${rule%%:*}
    cidr=${rule#*:}
    aws ec2 authorize-security-group-ingress --region "$REGION" --group-id "$SG_ID" \
        --protocol tcp --port "$port" --cidr "$cidr" 2>/dev/null || true
done

echo -e "${BLUE}Step 4: Finding the latest Ubuntu 22.04 AMI...${NC}"
AMI_ID=$(aws ssm get-parameter --region "$REGION" \
    --name '/aws/service/canonical/ubuntu/server/22.04/stable/current/amd64/hvm/ebs-gp2/ami-id' \
    --query 'Parameter.Value' --output text)

echo -e "${BLUE}Step 5: Launching EC2 instance...${NC}"
INSTANCE_ID=$(aws ec2 run-instances --region "$REGION" --image-id "$AMI_ID" \
    --instance-type "$INSTANCE_TYPE" --key-name "$KEY_NAME" --security-group-ids "$SG_ID" \
    --iam-instance-profile "Name=${PROFILE_NAME}" --metadata-options HttpTokens=required,HttpEndpoint=enabled \
    --user-data file://user-data.sh \
    --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=Project2-Web-Server},{Key=Project,Value=EC2-Setup}]' \
    --query 'Instances[0].InstanceId' --output text)

aws ec2 wait instance-running --region "$REGION" --instance-ids "$INSTANCE_ID"
PUBLIC_IP=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)

cat > instance-info.txt <<EOF
Region: $REGION
Instance ID: $INSTANCE_ID
Public IP: $PUBLIC_IP
Security Group: $SG_ID
Key Pair: ${KEY_NAME}.pem
SSH Command: ssh -i ${KEY_NAME}.pem ubuntu@$PUBLIC_IP
Web URL: http://$PUBLIC_IP
EOF

echo -e "${GREEN}✅ Deployment complete${NC}"
echo "Instance ID: $INSTANCE_ID"
echo "Web URL: http://$PUBLIC_IP"
echo "Wait a few minutes for cloud-init, then test: curl http://$PUBLIC_IP/health"
