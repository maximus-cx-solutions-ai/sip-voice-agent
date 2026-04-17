#!/bin/bash
set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Load outputs
source /tmp/vpc-outputs.env 2>/dev/null || true

REGION=${REGION:-${AWS_REGION:-us-west-2}}
PROJECT_NAME=${PROJECT_NAME:-sip-voice-agent}

if [ -z "$ELASTIC_IP" ]; then
    echo -e "${RED}Error: ELASTIC_IP not set. Run create-ec2.sh first.${NC}"
    exit 1
fi

echo -e "${GREEN}Setting up Chime SDK Voice in ${REGION}...${NC}"

# Create Voice Connector
echo "Creating Voice Connector..."
VC_RESPONSE=$(aws chime-sdk-voice create-voice-connector \
    --name "${PROJECT_NAME}-connector" \
    --no-require-encryption \
    --aws-region $REGION \
    --region $REGION)

VC_ID=$(echo $VC_RESPONSE | jq -r '.VoiceConnector.VoiceConnectorId')
echo "Voice Connector ID: $VC_ID"

# Configure Origination (where to send calls - our EC2)
echo "Configuring origination to EC2..."
aws chime-sdk-voice put-voice-connector-origination \
    --voice-connector-id $VC_ID \
    --origination '{
        "Routes": [
            {
                "Host": "'$ELASTIC_IP'",
                "Port": 5060,
                "Protocol": "UDP",
                "Priority": 1,
                "Weight": 1
            }
        ],
        "Disabled": false
    }' \
    --region $REGION

# Configure Termination
# Calculate /27 CIDR for the IP
IP_BASE=$(echo $ELASTIC_IP | cut -d. -f1-3)
CIDR="${IP_BASE}.96/27"

echo "Configuring termination with CIDR: $CIDR"
aws chime-sdk-voice put-voice-connector-termination \
    --voice-connector-id $VC_ID \
    --termination '{
        "CpsLimit": 1,
        "CallingRegions": ["US"],
        "CidrAllowedList": ["'$CIDR'"],
        "Disabled": false
    }' \
    --region $REGION

# Search for available phone numbers
echo "Searching for available phone numbers..."
PHONE_NUMBERS=$(aws chime-sdk-voice search-available-phone-numbers \
    --phone-number-type Local \
    --country US \
    --max-results 3 \
    --region $REGION \
    --query 'E164PhoneNumbers' \
    --output json)

echo "Available numbers:"
echo $PHONE_NUMBERS | jq -r '.[]'

# Get first available number
PHONE_NUMBER=$(echo $PHONE_NUMBERS | jq -r '.[0]')
echo ""
echo -e "${YELLOW}Ordering phone number: $PHONE_NUMBER${NC}"

# Order the phone number
ORDER_ID=$(aws chime-sdk-voice create-phone-number-order \
    --product-type VoiceConnector \
    --e164-phone-numbers "$PHONE_NUMBER" \
    --region $REGION \
    --query 'PhoneNumberOrder.PhoneNumberOrderId' \
    --output text)

echo "Order ID: $ORDER_ID"
echo "Waiting for order to complete..."
sleep 5

# Check order status
ORDER_STATUS=$(aws chime-sdk-voice get-phone-number-order \
    --phone-number-order-id $ORDER_ID \
    --region $REGION \
    --query 'PhoneNumberOrder.Status' \
    --output text)

echo "Order status: $ORDER_STATUS"

# Associate phone number with voice connector
echo "Associating phone number with Voice Connector..."
aws chime-sdk-voice associate-phone-numbers-with-voice-connector \
    --voice-connector-id $VC_ID \
    --e164-phone-numbers "$PHONE_NUMBER" \
    --region $REGION

echo -e "${GREEN}Chime SDK Voice setup complete!${NC}"
echo ""
echo "Voice Connector ID: $VC_ID"
echo "Phone Number: $PHONE_NUMBER"
echo ""
echo "Call $PHONE_NUMBER to reach your AI agent!"

# Save outputs
cat >> /tmp/vpc-outputs.env << EOF
VC_ID=$VC_ID
PHONE_NUMBER=$PHONE_NUMBER
EOF

# Also save to a more permanent location
cat > voice-agent-config.env << EOF
# Voice Agent Configuration
REGION=$REGION
VPC_ID=$VPC_ID
SUBNET_ID=$SUBNET_ID
SG_ID=$SG_ID
INSTANCE_ID=$INSTANCE_ID
ELASTIC_IP=$ELASTIC_IP
KEY_FILE=$KEY_FILE
VC_ID=$VC_ID
PHONE_NUMBER=$PHONE_NUMBER
EOF

echo ""
echo "Configuration saved to voice-agent-config.env"
