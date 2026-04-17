#!/bin/bash
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

echo -e "${GREEN}"
echo "╔═══════════════════════════════════════════════════════════╗"
echo "║           SIP Voice Agent - Deployment Script             ║"
echo "║     Low-latency AI voice agent for phone calls            ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo -e "${NC}"

# Check prerequisites
echo "Checking prerequisites..."
command -v aws >/dev/null 2>&1 || { echo -e "${RED}AWS CLI not found. Please install it first.${NC}"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo -e "${RED}jq not found. Please install it first.${NC}"; exit 1; }

# Check AWS credentials
aws sts get-caller-identity >/dev/null 2>&1 || { echo -e "${RED}AWS credentials not configured. Run 'aws configure' first.${NC}"; exit 1; }

echo -e "${GREEN}Prerequisites OK!${NC}"
echo ""

# Get configuration from user
echo -e "${YELLOW}=== Configuration ===${NC}"
echo ""

read -p "AWS Region [us-west-2]: " AWS_REGION
AWS_REGION=${AWS_REGION:-us-west-2}
export AWS_REGION

read -p "EC2 Instance Type [t3.large]: " INSTANCE_TYPE
INSTANCE_TYPE=${INSTANCE_TYPE:-t3.large}
export INSTANCE_TYPE

echo ""
echo -e "${YELLOW}⚠️  BEDROCK MODEL ACCESS${NC}"
echo "You need to request model access in the AWS Bedrock console."
echo "Go to: AWS Console → Bedrock → Model Access → Request access"
echo ""
echo "Available models (use inference profile format):"
echo "  1. us.anthropic.claude-sonnet-4-6 (recommended)"
echo "  2. us.anthropic.claude-3-5-haiku-20241022-v1:0 (fast/cheap)"
echo "  3. us.anthropic.claude-3-7-sonnet-20250219-v1:0"
echo ""
read -p "Bedrock Model [us.anthropic.claude-sonnet-4-6]: " BEDROCK_MODEL
BEDROCK_MODEL=${BEDROCK_MODEL:-us.anthropic.claude-sonnet-4-6}
export BEDROCK_MODEL

echo ""
echo "Agent use case:"
echo "  1. bank - Banking customer service"
echo "  2. pizza - Pizza ordering"
echo "  3. appointment - Appointment scheduling"
echo "  4. custom - Blank template"
read -p "Choose [1]: " USE_CASE
USE_CASE=${USE_CASE:-1}

case $USE_CASE in
    1|bank) AGENT_FILE="examples/bank-agent.py" ;;
    2|pizza) AGENT_FILE="examples/pizza-agent.py" ;;
    3|appointment) AGENT_FILE="examples/appointment-agent.py" ;;
    4|custom) AGENT_FILE="examples/custom-template.py" ;;
    *) AGENT_FILE="examples/bank-agent.py" ;;
esac

read -p "Agent Name [Clarissa]: " AGENT_NAME
AGENT_NAME=${AGENT_NAME:-Clarissa}

read -p "Business Name [First National Bank]: " BUSINESS_NAME
BUSINESS_NAME=${BUSINESS_NAME:-First National Bank}

echo ""
echo -e "${GREEN}Configuration Summary:${NC}"
echo "  Region: $AWS_REGION"
echo "  Instance: $INSTANCE_TYPE"
echo "  Model: $BEDROCK_MODEL"
echo "  Agent: $AGENT_FILE"
echo "  Name: $AGENT_NAME @ $BUSINESS_NAME"
echo ""
read -p "Proceed? (y/n) " CONFIRM
if [ "$CONFIRM" != "y" ]; then
    echo "Cancelled."
    exit 0
fi

# Run infrastructure scripts
echo ""
echo -e "${GREEN}=== Phase 1: Creating AWS Infrastructure ===${NC}"
cd infrastructure
./create-vpc.sh
./create-ec2.sh
./create-chime.sh
cd ..

# Load outputs
source /tmp/vpc-outputs.env

echo ""
echo -e "${GREEN}=== Phase 2: Setting up EC2 ===${NC}"

# Wait for EC2 to be ready for SSH
echo "Waiting for EC2 to be ready..."
sleep 30

# Copy files to EC2
echo "Copying files to EC2..."
scp -i $KEY_FILE -o StrictHostKeyChecking=no -r ec2-setup/* ubuntu@$ELASTIC_IP:~/

# Copy selected agent
scp -i $KEY_FILE -o StrictHostKeyChecking=no $AGENT_FILE ubuntu@$ELASTIC_IP:~/agent/agent.py

# Update agent configuration
ssh -i $KEY_FILE -o StrictHostKeyChecking=no ubuntu@$ELASTIC_IP "
    sed -i 's/AGENT_NAME = .*/AGENT_NAME = \"$AGENT_NAME\"/' ~/agent/agent.py
    sed -i 's/BUSINESS_NAME = .*/BUSINESS_NAME = \"$BUSINESS_NAME\"/' ~/agent/agent.py
    sed -i 's/AWS_REGION = .*/AWS_REGION = \"$AWS_REGION\"/' ~/agent/agent.py
    sed -i 's/BEDROCK_MODEL = .*/BEDROCK_MODEL = \"$BEDROCK_MODEL\"/' ~/agent/agent.py
"

# Run bootstrap
echo "Running bootstrap on EC2..."
ssh -i $KEY_FILE -o StrictHostKeyChecking=no ubuntu@$ELASTIC_IP "chmod +x ~/bootstrap.sh && ~/bootstrap.sh"

# Start services
echo "Starting services..."
ssh -i $KEY_FILE -o StrictHostKeyChecking=no ubuntu@$ELASTIC_IP "cd ~/sip-agent && docker compose up -d --build"

# Create SIP trunk
echo "Creating SIP trunk..."
ssh -i $KEY_FILE -o StrictHostKeyChecking=no ubuntu@$ELASTIC_IP "
    source ~/.livekit/env
    export LIVEKIT_URL=ws://localhost:7880
    source ~/sip-agent/.env
    export LIVEKIT_API_KEY LIVEKIT_API_SECRET
    
    ~/.livekit/bin/lk sip trunk create \
        --name 'voice-agent-trunk' \
        --numbers '+1*' \
        --inbound
    
    ~/.livekit/bin/lk sip dispatch create \
        --name 'route-to-agent' \
        --trunk-ids '*' \
        --room-pattern 'call-_{caller_number}_{rand}' \
        --default
"

echo ""
echo -e "${GREEN}╔═══════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║                  DEPLOYMENT COMPLETE!                      ║${NC}"
echo -e "${GREEN}╚═══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "📞 ${GREEN}Phone Number: $PHONE_NUMBER${NC}"
echo ""
echo "Call that number to talk to your AI agent!"
echo ""
echo "Resources created:"
echo "  EC2 Instance: $INSTANCE_ID ($ELASTIC_IP)"
echo "  Voice Connector: $VC_ID"
echo "  SSH: ssh -i $KEY_FILE ubuntu@$ELASTIC_IP"
echo ""
echo -e "${YELLOW}⚠️  SECURITY WARNING${NC}"
echo "The EC2 IAM role has AdministratorAccess. For production:"
echo "  - Restrict IAM to Transcribe, Bedrock, Polly only"
echo "  - Limit security group to Chime SDK IP ranges"
echo "  - See docs/PRODUCTION.md for hardening guide"
echo ""
echo "To tear down: ./infrastructure/teardown.sh"
