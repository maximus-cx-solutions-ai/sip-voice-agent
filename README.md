# SIP Voice Agent

🚀 **Low-latency AI voice agent that replaces Amazon Connect flows**

Deploy a production-ready voice AI agent in minutes. Callers dial a phone number and instantly connect to an AI agent powered by AWS services (Transcribe, Bedrock, Polly).

## Why This Exists

Amazon Connect flows have **3-6 second latency** due to block-based architecture. This solution achieves **~700ms response times** using direct SIP integration.

## Architecture

```
┌─────────────┐     ┌──────────────────┐     ┌─────────────────┐
│   Caller    │────▶│  Chime SDK Voice │────▶│   EC2 Instance  │
│  (Phone)    │     │ (+1-XXX-XXX-XXXX)│     │                 │
└─────────────┘     └──────────────────┘     │  ┌───────────┐  │
                              │               │  │ LiveKit   │  │
                              │ SIP INVITE    │  │   SIP     │  │
                              ▼               │  └─────┬─────┘  │
                    ┌──────────────────┐     │        │        │
                    │  Voice Connector  │────▶│  ┌─────▼─────┐  │
                    │  (Routes to EC2)  │     │  │ LiveKit   │  │
                    └──────────────────┘     │  │  Server   │  │
                                             │  └─────┬─────┘  │
                                             │  ┌─────▼─────┐  │
                                             │  │   Voice   │  │
                                             │  │   Agent   │  │
                                             │  └───────────┘  │
                                             └─────────────────┘
                                                      │
                    ┌──────────────────┬──────────────┼──────────────┐
                    ▼                  ▼              ▼              │
          ┌──────────────┐   ┌──────────────┐   ┌──────────────┐    │
          │AWS Transcribe│   │ AWS Bedrock  │   │  AWS Polly   │    │
          │    (STT)     │   │  (Claude)    │   │    (TTS)     │    │
          └──────────────┘   └──────────────┘   └──────────────┘    │
```

## Quick Start

### Prerequisites

1. **AWS CLI** configured with credentials
2. **Bedrock Model Access** - Go to AWS Console → Bedrock → Model Access and request access to your chosen Claude model

### Deploy

```bash
# Clone this repo
git clone <repo-url>
cd sip-voice-agent

# Run the deployment script
./deploy.sh
```

The script will prompt you for:
- AWS Region (default: us-west-2)
- EC2 Instance Type (default: t3.large)
- Bedrock Model (e.g., us.anthropic.claude-sonnet-4-6)
- Agent Use Case (bank, pizza, appointment, custom)

### Test

Call the phone number provided at the end of deployment. The AI agent will answer!

## Agent Examples

| Example | Description |
|---------|-------------|
| `examples/bank-agent.py` | Banking customer service (balance, transfers, card issues) |
| `examples/pizza-agent.py` | Pizza ordering with menu and delivery |
| `examples/appointment-agent.py` | Appointment scheduling and management |
| `examples/custom-template.py` | Blank template for custom agents |

## Technology Stack

| Component | Technology |
|-----------|------------|
| Phone Number | Chime SDK Voice |
| SIP Routing | Chime Voice Connector |
| SIP Server | LiveKit SIP |
| Media Server | LiveKit Server |
| STT | AWS Transcribe Streaming |
| LLM | AWS Bedrock (Claude) |
| TTS | AWS Polly (Generative) |
| Agent Framework | LiveKit Agents |

## Customization

See [docs/CUSTOMIZATION.md](docs/CUSTOMIZATION.md) for how to:
- Create your own agent persona
- Add custom tools
- Pre-load customer data from caller ID
- Integrate with your backend systems

## Security Warning

⚠️ **The default deployment uses AdministratorAccess IAM policy for simplicity.**

For production, see [docs/PRODUCTION.md](docs/PRODUCTION.md) to:
- Restrict IAM permissions
- Limit security group to Chime IP ranges
- Enable SIP TLS
- Add monitoring

## Cleanup

```bash
./infrastructure/teardown.sh
```

This will remove all AWS resources created by the deployment.

## Documentation

- [Architecture Details](docs/ARCHITECTURE.md)
- [Customization Guide](docs/CUSTOMIZATION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Production Hardening](docs/PRODUCTION.md)

## License

MIT
