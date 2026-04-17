#!/bin/bash
set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

REGION=${AWS_REGION:-us-west-2}
PROJECT_NAME=${PROJECT_NAME:-sip-voice-agent}

echo -e "${GREEN}Creating VPC infrastructure in ${REGION}...${NC}"

# Check for existing default VPC
DEFAULT_VPC=$(aws ec2 describe-vpcs --filters "Name=isDefault,Values=true" --region $REGION --query 'Vpcs[0].VpcId' --output text 2>/dev/null || echo "None")

if [ "$DEFAULT_VPC" != "None" ] && [ "$DEFAULT_VPC" != "null" ]; then
    echo -e "${YELLOW}Default VPC found: $DEFAULT_VPC${NC}"
    read -p "Use default VPC? (y/n) " USE_DEFAULT
    if [ "$USE_DEFAULT" = "y" ]; then
        VPC_ID=$DEFAULT_VPC
        SUBNET_ID=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" --region $REGION --query 'Subnets[0].SubnetId' --output text)
        echo "Using VPC: $VPC_ID, Subnet: $SUBNET_ID"
    fi
fi

if [ -z "$VPC_ID" ]; then
    echo "Creating new VPC..."
    VPC_ID=$(aws ec2 create-vpc --cidr-block 10.0.0.0/16 --region $REGION --query 'Vpc.VpcId' --output text)
    aws ec2 create-tags --resources $VPC_ID --tags Key=Name,Value=${PROJECT_NAME}-vpc --region $REGION
    aws ec2 modify-vpc-attribute --vpc-id $VPC_ID --enable-dns-hostnames --region $REGION
    
    # Create Internet Gateway
    IGW_ID=$(aws ec2 create-internet-gateway --region $REGION --query 'InternetGateway.InternetGatewayId' --output text)
    aws ec2 create-tags --resources $IGW_ID --tags Key=Name,Value=${PROJECT_NAME}-igw --region $REGION
    aws ec2 attach-internet-gateway --vpc-id $VPC_ID --internet-gateway-id $IGW_ID --region $REGION
    
    # Create Subnet
    SUBNET_ID=$(aws ec2 create-subnet --vpc-id $VPC_ID --cidr-block 10.0.1.0/24 --availability-zone ${REGION}a --region $REGION --query 'Subnet.SubnetId' --output text)
    aws ec2 create-tags --resources $SUBNET_ID --tags Key=Name,Value=${PROJECT_NAME}-subnet --region $REGION
    aws ec2 modify-subnet-attribute --subnet-id $SUBNET_ID --map-public-ip-on-launch --region $REGION
    
    # Create Route Table
    RTB_ID=$(aws ec2 create-route-table --vpc-id $VPC_ID --region $REGION --query 'RouteTable.RouteTableId' --output text)
    aws ec2 create-tags --resources $RTB_ID --tags Key=Name,Value=${PROJECT_NAME}-rtb --region $REGION
    aws ec2 create-route --route-table-id $RTB_ID --destination-cidr-block 0.0.0.0/0 --gateway-id $IGW_ID --region $REGION
    aws ec2 associate-route-table --subnet-id $SUBNET_ID --route-table-id $RTB_ID --region $REGION
    
    echo -e "${GREEN}Created VPC: $VPC_ID${NC}"
fi

# Create Security Group
echo "Creating security group..."
SG_ID=$(aws ec2 create-security-group \
    --group-name ${PROJECT_NAME}-sg \
    --description "SIP Voice Agent - SSH, SIP, RTP" \
    --vpc-id $VPC_ID \
    --region $REGION \
    --query 'GroupId' --output text 2>/dev/null || \
    aws ec2 describe-security-groups --filters "Name=group-name,Values=${PROJECT_NAME}-sg" "Name=vpc-id,Values=$VPC_ID" --region $REGION --query 'SecurityGroups[0].GroupId' --output text)

# Add rules (ignore errors if rules exist)
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port 22 --cidr 0.0.0.0/0 --region $REGION 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port 5060 --cidr 0.0.0.0/0 --region $REGION 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol udp --port 5060 --cidr 0.0.0.0/0 --region $REGION 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port 7880 --cidr 0.0.0.0/0 --region $REGION 2>/dev/null || true
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol udp --port 10000-20000 --cidr 0.0.0.0/0 --region $REGION 2>/dev/null || true

echo -e "${GREEN}Security Group: $SG_ID${NC}"

# Save outputs
cat > /tmp/vpc-outputs.env << EOF
VPC_ID=$VPC_ID
SUBNET_ID=$SUBNET_ID
SG_ID=$SG_ID
REGION=$REGION
EOF

echo -e "${GREEN}VPC setup complete!${NC}"
echo "Outputs saved to /tmp/vpc-outputs.env"
cat /tmp/vpc-outputs.env
