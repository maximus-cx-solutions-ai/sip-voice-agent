# SIP Voice Agent Skill

A skill for deploying low-latency AI voice agents that replace Amazon Connect flows.

## Quick Start

```bash
./deploy.sh
```

## What It Does

1. Creates AWS infrastructure (VPC, EC2, Security Groups)
2. Sets up Chime SDK Voice with phone number
3. Deploys LiveKit + voice agent on EC2
4. Configures SIP routing

## Requirements

- AWS CLI configured
- Bedrock model access (request in console first)

## Triggers

Use phrases like:
- "Deploy a voice agent"
- "Create a phone AI"
- "Set up call center AI"
- "Replace Amazon Connect"

## Configuration Options

| Option | Default | Description |
|--------|---------|-------------|
| aws_region | us-west-2 | AWS region |
| instance_type | t3.large | EC2 size |
| bedrock_model | claude-sonnet-4-6 | LLM model |
| agent_type | bank | Template (bank/pizza/appointment/custom) |
| agent_name | Clarissa | Agent's name |
| business_name | First National Bank | Your company |

## Architecture

```
Phone → Chime Voice → EC2 (LiveKit SIP) → Transcribe → Bedrock → Polly → Phone
```

~700ms latency vs 3-6s with traditional IVR.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details.
