#!/bin/bash
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${GREEN}=== SIP Voice Agent Bootstrap ===${NC}"

# Update system
echo "Updating system..."
sudo apt-get update -qq
sudo apt-get install -y -qq docker.io docker-compose-v2 jq curl

# Start Docker
sudo systemctl enable docker
sudo systemctl start docker
sudo usermod -aG docker $USER

# Install LiveKit CLI
echo "Installing LiveKit CLI..."
curl -sSL https://get.livekit.io/cli | bash
export PATH=$PATH:$HOME/.livekit/bin

# Create project directory
mkdir -p ~/sip-agent/agent
cd ~/sip-agent

# Generate LiveKit credentials
echo "Generating LiveKit credentials..."
API_KEY="API$(openssl rand -hex 8)"
API_SECRET=$(openssl rand -hex 32)

# Get public IP
PUBLIC_IP=$(curl -s http://169.254.169.254/latest/meta-data/public-ipv4 || curl -s ifconfig.me)
PRIVATE_IP=$(curl -s http://169.254.169.254/latest/meta-data/local-ipv4 || hostname -I | awk '{print $1}')

echo "Public IP: $PUBLIC_IP"
echo "Private IP: $PRIVATE_IP"

# Create .env file
cat > .env << EOF
LIVEKIT_API_KEY=$API_KEY
LIVEKIT_API_SECRET=$API_SECRET
AWS_REGION=${AWS_REGION:-us-west-2}
PUBLIC_IP=$PUBLIC_IP
EOF

# Create docker-compose.yml
cat > docker-compose.yml << 'DCOMPOSE'
services:
  redis:
    image: redis:7-alpine
    restart: unless-stopped
    ports:
      - "6379:6379"
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 5

  livekit:
    image: livekit/livekit-server:latest
    command: --config /etc/livekit.yaml
    restart: unless-stopped
    depends_on:
      redis:
        condition: service_healthy
    volumes:
      - ./livekit.yaml:/etc/livekit.yaml:ro
    ports:
      - "7880:7880"

  sip:
    image: livekit/sip:latest
    restart: unless-stopped
    depends_on:
      - livekit
      - redis
    network_mode: host
    volumes:
      - ./sip-config.yaml:/etc/sip-config.yaml:ro
    command: --config /etc/sip-config.yaml

  agent:
    build: ./agent
    restart: unless-stopped
    depends_on:
      - livekit
    environment:
      - LIVEKIT_URL=ws://livekit:7880
      - LIVEKIT_API_KEY=${LIVEKIT_API_KEY}
      - LIVEKIT_API_SECRET=${LIVEKIT_API_SECRET}
      - AWS_REGION=${AWS_REGION:-us-west-2}
DCOMPOSE

# Create livekit.yaml
cat > livekit.yaml << LKCONFIG
port: 7880
rtc:
  port_range_start: 10000
  port_range_end: 20000
  use_external_ip: true
redis:
  address: redis:6379
keys:
  $API_KEY: $API_SECRET
logging:
  level: info
LKCONFIG

# Create sip-config.yaml
cat > sip-config.yaml << SIPCONFIG
log_level: info
api_key: $API_KEY
api_secret: $API_SECRET
ws_url: ws://127.0.0.1:7880
redis:
  address: 127.0.0.1:6379
sip_port: 5060
rtp_port: 10000-20000
health_port: 8080
SIPCONFIG

echo -e "${GREEN}Bootstrap complete!${NC}"
echo ""
echo "Next steps:"
echo "1. Copy your agent.py to ~/sip-agent/agent/"
echo "2. Run: cd ~/sip-agent && docker compose up -d --build"
echo "3. Create SIP trunk with: lk sip trunk create ..."
echo ""
echo "Credentials saved to ~/sip-agent/.env"
