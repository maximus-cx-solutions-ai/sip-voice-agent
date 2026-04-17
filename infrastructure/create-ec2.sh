#!/bin/bash
set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Load VPC outputs
source /tmp/vpc-outputs.env 2>/dev/null || true

REGION=${REGION:-${AWS_REGION:-us-west-2}}
PROJECT_NAME=${PROJECT_NAME:-sip-voice-agent}
INSTANCE_TYPE=${INSTANCE_TYPE:-t3.large}

echo -e "${GREEN}Creating EC2 instance in ${REGION}...${NC}"

# Create IAM Role
echo "Creating IAM role..."
ROLE_NAME="${PROJECT_NAME}-role"

# Create trust policy
cat > /tmp/trust-policy.json << 'TRUSTEOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {"Service": "ec2.amazonaws.com"},
      "Action": "sts:AssumeRole"
    }
  ]
}
TRUSTEOF

aws iam create-role --role-name $ROLE_NAME --assume-role-policy-document file:///tmp/trust-policy.json 2>/dev/null || true
aws iam attach-role-policy --role-name $ROLE_NAME --policy-arn arn:aws:iam::aws:policy/AdministratorAccess 2>/dev/null || true

echo -e "${YELLOW}⚠️  WARNING: Using AdministratorAccess policy. Restrict for production!${NC}"

# Create instance profile
aws iam create-instance-profile --instance-profile-name $ROLE_NAME 2>/dev/null || true
aws iam add-role-to-instance-profile --instance-profile-name $ROLE_NAME --role-name $ROLE_NAME 2>/dev/null || true

# Wait for instance profile to be available
echo "Waiting for instance profile..."
sleep 10

# Create key pair
KEY_NAME="${PROJECT_NAME}-key"
KEY_FILE="${PROJECT_NAME}-key.pem"

if [ ! -f "$KEY_FILE" ]; then
    echo "Creating SSH key pair..."
    aws ec2 create-key-pair --key-name $KEY_NAME --region $REGION --query 'KeyMaterial' --output text > $KEY_FILE 2>/dev/null || true
    chmod 400 $KEY_FILE
fi

# Get latest Ubuntu 24.04 AMI
echo "Finding Ubuntu 24.04 AMI..."
AMI_ID=$(aws ec2 describe-images \
    --owners 099720109477 \
    --filters "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*" \
    --query 'Images | sort_by(@, &CreationDate) | [-1].ImageId' \
    --output text \
    --region $REGION)

echo "Using AMI: $AMI_ID"

# Launch instance
echo "Launching EC2 instance..."
INSTANCE_ID=$(aws ec2 run-instances \
    --image-id $AMI_ID \
    --instance-type $INSTANCE_TYPE \
    --key-name $KEY_NAME \
    --security-group-ids $SG_ID \
    --subnet-id $SUBNET_ID \
    --iam-instance-profile Name=$ROLE_NAME \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=${PROJECT_NAME}}]" \
    --region $REGION \
    --query 'Instances[0].InstanceId' \
    --output text)

echo "Instance ID: $INSTANCE_ID"
echo "Waiting for instance to be running..."
aws ec2 wait instance-running --instance-ids $INSTANCE_ID --region $REGION

# Allocate Elastic IP
echo "Allocating Elastic IP..."
ALLOC_ID=$(aws ec2 allocate-address --domain vpc --region $REGION --query 'AllocationId' --output text)
ELASTIC_IP=$(aws ec2 describe-addresses --allocation-ids $ALLOC_ID --region $REGION --query 'Addresses[0].PublicIp' --output text)

# Associate Elastic IP
aws ec2 associate-address --instance-id $INSTANCE_ID --allocation-id $ALLOC_ID --region $REGION

echo -e "${GREEN}EC2 instance created!${NC}"
echo ""
echo "Instance ID: $INSTANCE_ID"
echo "Elastic IP: $ELASTIC_IP"
echo "SSH Key: $KEY_FILE"
echo ""
echo "SSH command:"
echo -e "${GREEN}ssh -i $KEY_FILE ubuntu@$ELASTIC_IP${NC}"

# Save outputs
cat >> /tmp/vpc-outputs.env << EOF
INSTANCE_ID=$INSTANCE_ID
ELASTIC_IP=$ELASTIC_IP
KEY_FILE=$KEY_FILE
EOF

echo ""
echo "Outputs saved to /tmp/vpc-outputs.env"
