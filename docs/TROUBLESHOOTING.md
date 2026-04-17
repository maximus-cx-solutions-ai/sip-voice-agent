# Troubleshooting Guide

## Quick Diagnostics

SSH to EC2 and run:
```bash
# Check all services running
docker compose ps

# Check agent logs
docker compose logs -f agent

# Check SIP logs  
docker compose logs -f livekit-sip

# Test SIP endpoint
apt install -y sipsak
sipsak -s sip:test@localhost:5060 -v
```

---

## Common Issues

### 1. "Bedrock validation error" or "Model not found"

**Symptom:** Agent crashes with model validation error

**Causes:**
1. Wrong model ID format
2. Model access not enabled

**Fix:**
```python
# WRONG:
BEDROCK_MODEL = "anthropic.claude-sonnet-4-6"

# CORRECT (use inference profile):
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"
```

Also verify model access: AWS Console → Bedrock → Model Access

### 2. Calls Don't Connect / No Audio

**Symptom:** Phone rings but no response, or one-way audio

**Check:**
```bash
# Is SIP responding?
sipsak -s sip:test@localhost:5060 -v

# Is LiveKit SIP running?
docker compose logs livekit-sip | tail -50

# Check Voice Connector origination
aws chime-sdk-voice get-voice-connector-origination \
  --voice-connector-id <VC_ID>
```

**Common fixes:**
- Verify EC2 security group allows UDP 5060 and 10000-20000
- Check Voice Connector origination points to correct EC2 IP
- Ensure LiveKit SIP is using network_mode: host

### 3. "Connection refused" in SIP logs

**Symptom:** LiveKit SIP can't connect to Redis or LiveKit Server

**Cause:** Docker networking issue with network_mode: host

**Fix in docker-compose.yml:**
```yaml
livekit-sip:
  # WRONG: 
  # REDIS_URL: redis://redis:6379
  # LIVEKIT_WS_URL: ws://livekit:7880
  
  # CORRECT (must use localhost):
  environment:
    REDIS_URL: redis://127.0.0.1:6379
    LIVEKIT_WS_URL: ws://127.0.0.1:7880
```

Also ensure Redis exposes port to host:
```yaml
redis:
  ports:
    - "6379:6379"  # Required!
```

### 4. Agent Joins But Doesn't Speak

**Symptom:** Logs show agent joined room but no greeting

**Check:**
```bash
# Look for errors
docker compose logs agent | grep -i error

# Check AWS credentials
docker compose exec agent aws sts get-caller-identity
```

**Common causes:**
- Missing AWS credentials (EC2 instance role not attached)
- TTS error (Polly not accessible)
- Exception in entrypoint before `session.say()`

### 5. High Latency (>2 seconds)

**Symptom:** Long pauses between user speech and agent response

**Diagnose:**
```bash
# Watch timing in logs
docker compose logs -f agent 2>&1 | grep -E 'stt|llm|tts|latency'
```

**Fixes:**
1. **STT slow:** Check AWS Transcribe quotas
2. **LLM slow:** Use faster model (claude-3.5-haiku)
3. **TTS slow:** Ensure using Polly generative voices
4. **Network:** Verify EC2 in same region as AWS services
5. **Prompt too long:** Shorten system prompt

### 6. "Too many requests" / Throttling

**Symptom:** Errors about rate limits or throttling

**Cause:** AWS service quotas exceeded

**Check quotas:**
- Bedrock: Console → Bedrock → Quotas
- Transcribe: Console → Service Quotas → Transcribe
- Polly: Console → Service Quotas → Polly

**Fix:** Request quota increase in AWS Console

### 7. Tools Not Working

**Symptom:** Agent says it will do something but tool never executes

**Check:**
```python
# Tools must be:
# 1. Async functions
# 2. Decorated with @llm.function_tool()
# 3. Have docstring (description for LLM)
# 4. Return strings

# WRONG:
def my_tool(x):  # Not async, no decorator
    return 123   # Returns int

# CORRECT:
@llm.function_tool()
async def my_tool(x: str) -> str:
    """Description for LLM"""
    return "result"
```

### 8. Phone Number Not Routing

**Symptom:** Calls get "number not in service" or wrong destination

**Check:**
```bash
# Verify number associated with Voice Connector
aws chime-sdk-voice list-phone-numbers | jq '.PhoneNumbers[] | select(.E164PhoneNumber=="+1XXXXXXXXXX")'

# Check Voice Connector config
aws chime-sdk-voice get-voice-connector --voice-connector-id <VC_ID>
```

**Fix:** Reassociate phone number:
```bash
aws chime-sdk-voice associate-phone-numbers-with-voice-connector \
  --voice-connector-id <VC_ID> \
  --e164-phone-numbers "+1XXXXXXXXXX"
```

---

## Logs to Collect for Support

When reporting issues, gather:

```bash
# System info
uname -a
docker --version
docker compose version

# Service status
docker compose ps
docker compose logs --tail=100 > all-logs.txt

# AWS config
aws sts get-caller-identity
aws chime-sdk-voice get-voice-connector --voice-connector-id <VC_ID>

# Network
netstat -tlnp | grep -E '5060|7880|6379'
```

---

## Restarting Services

```bash
# Restart everything
docker compose down && docker compose up -d

# Restart just agent (after code changes)
docker compose up -d --build agent

# Full reset
docker compose down -v
docker compose up -d
```

---

## Emergency Recovery

If everything is broken:

```bash
# SSH to EC2
ssh -i ~/sip-agent-key.pem ubuntu@<IP>

# Full cleanup
cd ~/sip-agent
docker compose down -v
docker system prune -af

# Rebuild from scratch
docker compose up -d --build

# Recreate SIP trunk
source ~/.livekit/env
export LIVEKIT_URL=ws://localhost:7880
~/.livekit/bin/lk sip trunk create --name 'trunk' --numbers '+1*' --inbound
~/.livekit/bin/lk sip dispatch create --name 'dispatch' --trunk-ids '*' --default
```
