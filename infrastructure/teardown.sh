#!/bin/bash
set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Load config
if [ -f "voice-agent-config.env" ]; then
    source voice-agent-config.env
elif [ -f "/tmp/vpc-outputs.env" ]; then
    source /tmp/vpc-outputs.env
else
    echo -e "${RED}No configuration found. Please provide resource IDs manually.${NC}"
    exit 1
fi

echo -e "${YELLOW}⚠️  This will DELETE all voice agent resources!${NC}"
echo ""
echo "Resources to delete:"
echo "  - Phone Number: $PHONE_NUMBER"
echo "  - Voice Connector: $VC_ID"
echo "  - EC2 Instance: $INSTANCE_ID"
echo "  - Elastic IP associated with instance"
echo ""
read -p "Are you sure? (type 'yes' to confirm): " CONFIRM

if [ "$CONFIRM" != "yes" ]; then
    echo "Cancelled."
    exit 0
fi

echo ""
echo "Starting teardown..."

# Delete Chime resources
if [ -n "$PHONE_NUMBER" ]; then
    echo "Releasing phone number $PHONE_NUMBER..."
    PHONE_ID=$(aws chime-sdk-voice list-phone-numbers --region $REGION --query "PhoneNumbers[?E164PhoneNumber=='$PHONE_NUMBER'].PhoneNumberId" --output text 2>/dev/null || true)
    if [ -n "$PHONE_ID" ]; then
        aws chime-sdk-voice delete-phone-number --phone-number-id "$PHONE_ID" --region $REGION 2>/dev/null || true
    fi
fi

if [ -n "$VC_ID" ]; then
    echo "Deleting Voice Connector $VC_ID..."
    aws chime-sdk-voice delete-voice-connector --voice-connector-id $VC_ID --region $REGION 2>/dev/null || true
fi

# Release Elastic IP
if [ -n "$INSTANCE_ID" ]; then
    echo "Getting Elastic IP..."
    ALLOC_ID=$(aws ec2 describe-addresses --region $REGION --filters "Name=instance-id,Values=$INSTANCE_ID" --query 'Addresses[0].AllocationId' --output text 2>/dev/null || true)
    
    echo "Terminating EC2 instance $INSTANCE_ID..."
    aws ec2 terminate-instances --instance-ids $INSTANCE_ID --region $REGION 2>/dev/null || true
    
    echo "Waiting for instance to terminate..."
    aws ec2 wait instance-terminated --instance-ids $INSTANCE_ID --region $REGION 2>/dev/null || true
    
    if [ -n "$ALLOC_ID" ] && [ "$ALLOC_ID" != "None" ]; then
        echo "Releasing Elastic IP..."
        aws ec2 release-address --allocation-id $ALLOC_ID --region $REGION 2>/dev/null || true
    fi
fi

# Delete key pair
if [ -n "$KEY_FILE" ]; then
    KEY_NAME=$(basename $KEY_FILE .pem)
    echo "Deleting key pair $KEY_NAME..."
    aws ec2 delete-key-pair --key-name $KEY_NAME --region $REGION 2>/dev/null || true
    rm -f $KEY_FILE 2>/dev/null || true
fi

# Delete IAM role
PROJECT_NAME=${PROJECT_NAME:-sip-voice-agent}
ROLE_NAME="${PROJECT_NAME}-role"
echo "Cleaning up IAM role..."
aws iam remove-role-from-instance-profile --instance-profile-name $ROLE_NAME --role-name $ROLE_NAME 2>/dev/null || true
aws iam delete-instance-profile --instance-profile-name $ROLE_NAME 2>/dev/null || true
aws iam detach-role-policy --role-name $ROLE_NAME --policy-arn arn:aws:iam::aws:policy/AdministratorAccess 2>/dev/null || true
aws iam delete-role --role-name $ROLE_NAME 2>/dev/null || true

# Note: Not deleting VPC/subnet/security group as they may be shared
echo -e "${YELLOW}Note: VPC, subnet, and security group were NOT deleted (may be shared).${NC}"
echo "To delete manually:"
echo "  aws ec2 delete-security-group --group-id $SG_ID --region $REGION"

# Clean up config files
rm -f voice-agent-config.env /tmp/vpc-outputs.env 2>/dev/null || true

echo ""
echo -e "${GREEN}Teardown complete!${NC}"
