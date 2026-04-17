# Customization Guide

## Quick Start: Modify the Agent

The agent code is in `ec2-setup/agent/agent.py`. Edit these sections:

### 1. Configuration (top of file)
```python
AGENT_NAME = "Clarissa"           # Your agent's name
BUSINESS_NAME = "First National"  # Your company
AWS_REGION = "us-west-2"          # Your AWS region
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"  # Your model
```

### 2. Customer Database
```python
CUSTOMERS = {
    "+11234567890": {
        "name": "John Doe",
        "account_id": "12345",
        # Add any fields you need
    },
}
```

### 3. System Prompt
```python
def get_system_prompt(customer):
    return f"""You are {AGENT_NAME}, a helpful assistant at {BUSINESS_NAME}.
    
    CALLER: {customer['name']}
    
    Your instructions here...
    """
```

### 4. Tools
```python
@llm.function_tool()
async def your_tool(param1: str, param2: int = 0) -> str:
    """Description shown to LLM"""
    # Your logic
    return "Result"
```

### 5. Greeting
```python
await session.say(f"Hi {name}! How can I help?")
```

## Adding New Tools

Tools let your agent take actions. Examples:

### Database Lookup
```python
import aiosqlite

@llm.function_tool()
async def lookup_order(order_id: str) -> str:
    """Look up an order by ID"""
    async with aiosqlite.connect('/data/orders.db') as db:
        cursor = await db.execute(
            "SELECT * FROM orders WHERE id = ?", (order_id,)
        )
        row = await cursor.fetchone()
        if row:
            return f"Order {order_id}: Status={row[1]}, Total=${row[2]}"
        return f"Order {order_id} not found"
```

### API Call
```python
import httpx

@llm.function_tool()
async def check_weather(city: str) -> str:
    """Get current weather for a city"""
    async with httpx.AsyncClient() as client:
        resp = await client.get(
            f"https://api.weather.com/v1/current?city={city}&key=XXX"
        )
        data = resp.json()
        return f"{data['temp']}°F, {data['conditions']}"
```

### Send Notification
```python
import boto3

@llm.function_tool()
async def send_sms(phone: str, message: str) -> str:
    """Send SMS to customer"""
    sns = boto3.client('sns', region_name=AWS_REGION)
    sns.publish(PhoneNumber=phone, Message=message)
    return f"SMS sent to {phone}"
```

## Connecting to External Services

### Database (PostgreSQL)
```python
import asyncpg

# At startup
pool = await asyncpg.create_pool('postgresql://user:pass@host/db')

@llm.function_tool()
async def query_customer(customer_id: str) -> str:
    async with pool.acquire() as conn:
        row = await conn.fetchrow(
            "SELECT * FROM customers WHERE id = $1", customer_id
        )
        return str(dict(row)) if row else "Not found"
```

### REST API (with auth)
```python
import httpx
import os

API_KEY = os.environ.get('MY_API_KEY')

@llm.function_tool()
async def call_api(endpoint: str) -> str:
    async with httpx.AsyncClient() as client:
        resp = await client.get(
            f"https://api.example.com/{endpoint}",
            headers={"Authorization": f"Bearer {API_KEY}"}
        )
        return resp.text
```

### AWS Services
```python
import boto3

dynamodb = boto3.resource('dynamodb', region_name=AWS_REGION)
table = dynamodb.Table('Customers')

@llm.function_tool()
async def get_customer(phone: str) -> str:
    response = table.get_item(Key={'phone': phone})
    item = response.get('Item')
    return str(item) if item else "Not found"
```

## Advanced Agent Configuration

### Interruption Handling
```python
agent = Agent(
    # ... other config ...
    allow_interruptions=True,      # User can interrupt agent
    min_endpointing_delay=0.5,     # Seconds of silence before end-of-turn
)
```

### Multi-Language Support
```python
# Detect language and switch
agent = Agent(
    stt=aws.STT(region=AWS_REGION, language_code="en-US"),  # or es-US, fr-CA
    tts=aws.TTS(region=AWS_REGION, voice="Danielle"),       # French voice
)
```

### Custom Voices
Available Polly voices:
- **English:** Matthew, Joanna, Ruth (generative)
- **Spanish:** Lupe, Pedro
- **French:** Léa, Mathieu

```python
tts=aws.TTS(region=AWS_REGION, voice="Ruth")
```

## Environment Variables

Add secrets to `ec2-setup/.env`:
```bash
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...
AWS_REGION=us-west-2

# Add your own
DATABASE_URL=postgresql://...
MY_API_KEY=...
```

Access in agent:
```python
import os
DATABASE_URL = os.environ.get('DATABASE_URL')
```

## Deploying Changes

After editing agent code:

```bash
# SSH to EC2
ssh -i ~/sip-agent-key.pem ubuntu@<EC2_IP>

# Rebuild and restart agent
cd ~/sip-agent
docker compose up -d --build agent
```

## Testing Locally (Advanced)

You can test the agent without phone calls:

```bash
# Start LiveKit locally
docker run -d --name livekit \
  -p 7880:7880 -p 7881:7881 \
  livekit/livekit-server --dev

# Run agent
cd agent
pip install -r requirements.txt
export LIVEKIT_URL=ws://localhost:7880
export LIVEKIT_API_KEY=devkey
export LIVEKIT_API_SECRET=secret
python agent.py dev

# Connect via browser: https://meet.livekit.io/?tab=custom
# Enter ws://localhost:7880, devkey, secret
```

## Example: Healthcare Appointment Agent

```python
AGENT_NAME = "Sarah"
BUSINESS_NAME = "Metro Health Clinic"

APPOINTMENTS = {}  # In-memory (use database in production)

@llm.function_tool()
async def check_availability(date: str, doctor: str = "any") -> str:
    """Check available appointment slots"""
    # Mock data
    slots = ["9:00 AM", "10:30 AM", "2:00 PM", "3:30 PM"]
    return f"Available on {date}: {', '.join(slots)}"

@llm.function_tool()
async def book_appointment(date: str, time: str, reason: str) -> str:
    """Book an appointment"""
    conf = f"APT-{random.randint(10000, 99999)}"
    APPOINTMENTS[conf] = {"date": date, "time": time, "reason": reason}
    return f"Booked for {date} at {time}. Confirmation: {conf}"

@llm.function_tool()
async def cancel_appointment(confirmation: str) -> str:
    """Cancel an existing appointment"""
    if confirmation in APPOINTMENTS:
        del APPOINTMENTS[confirmation]
        return f"Appointment {confirmation} cancelled"
    return f"Appointment {confirmation} not found"

def get_system_prompt(customer):
    return f"""You are {AGENT_NAME}, a scheduling assistant at {BUSINESS_NAME}.

CALLER: {customer['name']}

Help patients:
- Check appointment availability
- Book new appointments  
- Cancel existing appointments
- Answer general questions about the clinic

Be warm and professional. Confirm details before booking."""
```

## Tips for Low Latency

1. **Pre-load data** - Put customer info in system prompt, avoid tool calls for basic info
2. **Short prompts** - Keep system prompt under 500 words
3. **Fast tools** - Cache data, use connection pools
4. **Concise responses** - Instruct agent to be brief
5. **Use haiku** - For simple use cases, Claude Haiku is 3x faster
