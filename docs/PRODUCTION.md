# Production Hardening Guide

## Security Checklist

### 1. IAM Role Restriction (CRITICAL)

The default setup uses AdministratorAccess. Replace with minimal permissions:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "Transcribe",
            "Effect": "Allow",
            "Action": [
                "transcribe:StartStreamTranscription",
                "transcribe:StartStreamTranscriptionWebSocket"
            ],
            "Resource": "*"
        },
        {
            "Sid": "Bedrock",
            "Effect": "Allow",
            "Action": [
                "bedrock:InvokeModel",
                "bedrock:InvokeModelWithResponseStream"
            ],
            "Resource": [
                "arn:aws:bedrock:*::foundation-model/anthropic.*",
                "arn:aws:bedrock:*:*:inference-profile/us.anthropic.*"
            ]
        },
        {
            "Sid": "Polly",
            "Effect": "Allow",
            "Action": [
                "polly:SynthesizeSpeech"
            ],
            "Resource": "*"
        }
    ]
}
```

Apply via:
```bash
aws iam put-role-policy \
  --role-name sip-voice-agent-role \
  --policy-name minimal-voice-agent \
  --policy-document file://policy.json

# Remove admin access
aws iam detach-role-policy \
  --role-name sip-voice-agent-role \
  --policy-arn arn:aws:iam::aws:policy/AdministratorAccess
```

### 2. Security Group Restriction

Limit inbound to Chime SDK IP ranges only:

```bash
# Get Chime SDK IP ranges (update periodically)
curl -s https://ip-ranges.amazonaws.com/ip-ranges.json | \
  jq -r '.prefixes[] | select(.service=="CHIME_VOICECONNECTOR") | .ip_prefix'

# Update security group
# Example for us-west-2:
aws ec2 authorize-security-group-ingress \
  --group-id sg-XXX \
  --protocol udp \
  --port 5060 \
  --cidr 99.77.253.0/24

# Remove 0.0.0.0/0 rule
aws ec2 revoke-security-group-ingress \
  --group-id sg-XXX \
  --protocol udp \
  --port 5060 \
  --cidr 0.0.0.0/0
```

### 3. Enable SIP TLS

For encrypted SIP signaling:

1. Obtain TLS certificate (ACM or Let's Encrypt)
2. Update Voice Connector origination to port 5061
3. Configure LiveKit SIP with TLS:

```yaml
# sip-config.yaml
sip:
  tls:
    cert_file: /certs/cert.pem
    key_file: /certs/key.pem
```

### 4. Secrets Management

Don't store secrets in plaintext. Use AWS Secrets Manager:

```python
import boto3
import json

def get_secret(secret_name):
    client = boto3.client('secretsmanager', region_name=AWS_REGION)
    response = client.get_secret_value(SecretId=secret_name)
    return json.loads(response['SecretString'])

# Usage
secrets = get_secret('voice-agent/config')
DATABASE_URL = secrets['database_url']
```

### 5. CloudWatch Monitoring

Add logging and alarms:

```bash
# Install CloudWatch agent
sudo apt install -y amazon-cloudwatch-agent

# Configure log shipping
cat > /opt/aws/amazon-cloudwatch-agent/etc/config.json << 'EOF'
{
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/sip-agent/*.log",
            "log_group_name": "voice-agent",
            "log_stream_name": "{instance_id}"
          }
        ]
      }
    }
  }
}
EOF

sudo systemctl restart amazon-cloudwatch-agent
```

Create alarms for:
- High latency (>2s response time)
- Error rate (>5% errors)
- CPU utilization (>80%)
- Failed calls

### 6. Rate Limiting

Protect against abuse:

```python
from collections import defaultdict
import time

CALL_LIMITS = defaultdict(list)  # phone -> [timestamps]
MAX_CALLS_PER_MINUTE = 3

def check_rate_limit(phone: str) -> bool:
    now = time.time()
    # Clean old entries
    CALL_LIMITS[phone] = [t for t in CALL_LIMITS[phone] if now - t < 60]
    
    if len(CALL_LIMITS[phone]) >= MAX_CALLS_PER_MINUTE:
        return False
    
    CALL_LIMITS[phone].append(now)
    return True

# In entrypoint:
if not check_rate_limit(phone):
    await session.say("Please wait before calling again.")
    return
```

### 7. Data Retention

Implement call logging with retention:

```python
import boto3
from datetime import datetime

dynamodb = boto3.resource('dynamodb')
table = dynamodb.Table('CallLogs')

async def log_call(phone: str, transcript: str, duration: int):
    table.put_item(Item={
        'phone': phone,
        'timestamp': datetime.utcnow().isoformat(),
        'transcript': transcript,
        'duration': duration,
        'ttl': int(time.time()) + (30 * 24 * 60 * 60)  # 30 day retention
    })
```

Enable DynamoDB TTL for automatic deletion.

---

## High Availability

### Multi-AZ Deployment

```
                    ┌─────────────────┐
                    │   Route 53      │
                    │  (Health Check) │
                    └────────┬────────┘
                             │
             ┌───────────────┼───────────────┐
             ▼               ▼               ▼
      ┌──────────┐    ┌──────────┐    ┌──────────┐
      │ EC2 AZ-a │    │ EC2 AZ-b │    │ EC2 AZ-c │
      └──────────┘    └──────────┘    └──────────┘
             │               │               │
             └───────────────┴───────────────┘
                             │
                    ┌────────▼────────┐
                    │ Voice Connector │
                    │ (Multi-Origin)  │
                    └─────────────────┘
```

Configure multiple origination endpoints:
```bash
aws chime-sdk-voice put-voice-connector-origination \
  --voice-connector-id vc-XXX \
  --origination '{
    "Routes": [
      {"Host": "10.0.1.100", "Port": 5060, "Priority": 1, "Weight": 50},
      {"Host": "10.0.2.100", "Port": 5060, "Priority": 1, "Weight": 50},
      {"Host": "10.0.3.100", "Port": 5060, "Priority": 2, "Weight": 100}
    ]
  }'
```

### Auto-Scaling

Create launch template and ASG:
```bash
# Create launch template from current instance
aws ec2 create-launch-template \
  --launch-template-name voice-agent \
  --source-instance-id i-XXX

# Create Auto Scaling Group
aws autoscaling create-auto-scaling-group \
  --auto-scaling-group-name voice-agent-asg \
  --launch-template LaunchTemplateName=voice-agent \
  --min-size 2 \
  --max-size 10 \
  --target-tracking-configuration file://scaling-policy.json
```

Scaling policy (scaling-policy.json):
```json
{
  "TargetTrackingConfiguration": {
    "PredefinedMetricSpecification": {
      "PredefinedMetricType": "ASGAverageCPUUtilization"
    },
    "TargetValue": 70.0
  }
}
```

---

## Cost Optimization

### Estimated Costs (per month, 10,000 calls averaging 3 minutes)

| Service | Usage | Cost |
|---------|-------|------|
| EC2 t3.large | 730 hrs | ~$60 |
| Chime Voice | 30,000 mins | ~$240 |
| Transcribe | 30,000 mins | ~$720 |
| Bedrock Claude | ~2M tokens | ~$20 |
| Polly | 15M chars | ~$60 |
| **Total** | | **~$1,100/mo** |

### Cost Reduction Tips

1. **Use Spot Instances** for non-critical environments
2. **Reserved Instances** for production (30-40% savings)
3. **Claude Haiku** instead of Sonnet (80% cheaper)
4. **Shorter prompts** = fewer tokens
5. **Cache common responses** in TTS

---

## Compliance

### HIPAA
- Enable encryption at rest (EBS, DynamoDB)
- Enable encryption in transit (TLS)
- Implement audit logging
- Sign BAA with AWS
- Don't log PHI in plaintext

### PCI-DSS
- Never log full card numbers
- Mask sensitive data in transcripts
- Implement access controls
- Regular security assessments

### GDPR
- Implement data deletion on request
- Document data processing
- Obtain consent for recording
- TTL on all stored data
