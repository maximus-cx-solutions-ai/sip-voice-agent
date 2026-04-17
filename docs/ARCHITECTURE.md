# Architecture Deep Dive

## Overview

This voice AI system achieves ~700ms response latency by eliminating the block-based architecture of traditional IVR systems like Amazon Connect (which has 3-6s latency).

## Why This is Fast

### Traditional IVR (Amazon Connect)
```
User speaks → Wait → STT block → Wait → Lambda → Wait → Lex → Wait → TTS block → Response
              3-6 seconds total
```

### This Architecture  
```
User speaks → Streaming STT → Live LLM → Streaming TTS → Response
              ~700ms total
```

Key differences:
1. **Streaming STT** - Transcription starts immediately, partial results available
2. **Early LLM invocation** - Can begin processing before speech fully complete
3. **Streaming TTS** - First words generated before full response complete
4. **Single pipeline** - No block transitions, no queue waits

## Component Details

### 1. Chime SDK Voice
**Purpose:** Provides PSTN phone number and routes calls to SIP endpoint

- Orders phone numbers in selected area code
- Creates Voice Connector (SIP trunk)
- Origination settings point to EC2 public IP:5060
- Supports 1+ concurrent calls (request CPS increase for volume)

**Why Chime?**
- AWS-native, no third-party vendors
- Direct SIP support (no WebRTC translation needed)
- Pay-per-minute pricing
- Same region as other AWS services

### 2. LiveKit SIP
**Purpose:** Receives SIP INVITE, bridges to WebRTC for media server

Configuration in `sip-config.yaml`:
```yaml
sip:
  log_level: info  
livekit_server:
  ws_url: ws://127.0.0.1:7880      # Internal connection
  api_key: ${LIVEKIT_API_KEY}
  api_secret: ${LIVEKIT_API_SECRET}
redis:
  address: 127.0.0.1:6379          # Must be localhost (network_mode: host)
```

**Critical:** Uses `network_mode: host` for proper RTP handling. Cannot use Docker networking.

### 3. LiveKit Server
**Purpose:** Real-time media routing, room management, agent dispatch

- Creates "rooms" for each call
- Routes audio between SIP participant and agent
- Handles multiple concurrent calls
- Provides WebSocket API for agents

### 4. LiveKit Agent
**Purpose:** The AI brain - STT → LLM → TTS pipeline

```python
agent = Agent(
    stt=aws.STT(region="us-west-2"),           # AWS Transcribe Streaming
    llm=aws.LLM(model="us.anthropic.claude-sonnet-4-6", region="us-west-2"),  # Bedrock
    tts=aws.TTS(region="us-west-2"),           # AWS Polly Generative
    tools=[...],                                # Function calling
    instructions="...",                         # System prompt
    allow_interruptions=True,                   # Can interrupt agent
    min_endpointing_delay=0.5,                 # Fast turn detection
)
```

### 5. AWS Services

**Transcribe (STT)**
- Streaming API for real-time transcription
- Partial results enable early LLM invocation
- Medical/legal vocabularies available

**Bedrock (LLM)**  
- Claude models for reasoning
- Function calling for tools
- MUST use inference profile format: `us.anthropic.claude-sonnet-4-6`

**Polly (TTS)**
- Generative voices for natural speech
- Neural voices as fallback
- SSML support for emphasis/pauses

## Call Flow

```
1. Caller dials +1-XXX-XXX-XXXX
         │
2. PSTN routes to Chime SDK Voice
         │
3. Chime Voice Connector sends SIP INVITE to EC2:5060
         │
4. LiveKit SIP receives INVITE, creates room
         │
5. LiveKit Agent joins room (triggered by dispatch rule)
         │
6. Agent extracts caller ID, loads customer data
         │
7. Agent generates greeting via TTS
         │
         ├─────────── CONVERSATION LOOP ───────────┐
         │                                          │
8. User speaks → Transcribe STT (streaming)        │
         │                                          │
9. Transcript → Bedrock Claude → Response          │
         │                                          │
10. Response → Polly TTS (streaming) → User hears  │
         │                                          │
         └──────────────────────────────────────────┘
         │
11. Call ends, room destroyed
```

## Tool Calling Flow

When the LLM decides to use a tool:

```
1. User asks: "What's my account balance?"
         │
2. LLM recognizes intent, calls check_balance(account_id="12345")
         │
3. Agent executes Python function (can call databases, APIs)
         │
4. Function returns: "$2,450.67"
         │
5. LLM incorporates result: "Your current balance is $2,450.67"
         │
6. TTS speaks response
```

Tool execution adds ~50-200ms depending on complexity.

## Latency Breakdown

| Component | Typical Latency |
|-----------|-----------------|
| SIP signaling | 50ms |
| STT (first partial) | 200ms |
| LLM response (first token) | 300ms |
| TTS (first audio) | 150ms |
| **Total first word** | **~700ms** |

## Scaling Considerations

### Single EC2 Limits
- t3.large: ~10 concurrent calls
- t3.xlarge: ~25 concurrent calls
- c6i.xlarge: ~50 concurrent calls

### For Higher Volume
- Multiple EC2 instances behind load balancer
- Chime Voice Connector supports multiple origination endpoints
- LiveKit Cloud for managed scaling

### Bottlenecks
1. **CPU** - TTS is most CPU-intensive
2. **Bedrock quotas** - Default TPM limits may throttle
3. **Chime CPS** - Request increase from AWS support

## Security Considerations

See [PRODUCTION.md](PRODUCTION.md) for hardening guide.

Quick checklist:
- [ ] Restrict IAM role (remove AdministratorAccess)
- [ ] Limit security group to Chime IP ranges
- [ ] Enable SIP TLS (port 5061)
- [ ] Add CloudWatch logging
- [ ] Implement rate limiting
