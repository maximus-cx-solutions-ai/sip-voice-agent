"""
Custom Voice Agent Template

A blank template for creating your own voice AI agent.
Fill in your business logic, tools, and customer data.

Instructions:
1. Update CONFIGURATION section with your settings
2. Add your customer database
3. Define your tools with @llm.function_tool()
4. Customize the system prompt
5. Update the greeting
"""

import asyncio
import logging
import random
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli, llm
from livekit.agents.voice import Agent, AgentSession
from livekit.plugins import aws

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("voice-agent")

# =============================================================================
# CONFIGURATION - Update these for your use case
# =============================================================================
AGENT_NAME = "Alex"
BUSINESS_NAME = "Your Business"
AWS_REGION = "us-west-2"
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"  # Change to your approved model

# =============================================================================
# CUSTOMER DATABASE - Add your customers here (optional)
# Key by phone number in E.164 format: +1XXXXXXXXXX
# =============================================================================
CUSTOMERS = {
    "+11234567890": {
        "name": "John Doe",
        "account_id": "12345",
        # Add any customer-specific data here
    },
    "default": {
        "name": "Valued Customer",
        "account_id": "GUEST",
    }
}

# Global to store current caller's data
CURRENT_CUSTOMER = None

# =============================================================================
# SYSTEM PROMPT - Customize your agent's personality and instructions
# =============================================================================
def get_system_prompt(customer):
    return f"""You are {AGENT_NAME}, a helpful assistant at {BUSINESS_NAME}.

CALLER INFORMATION:
- Name: {customer['name']}
- Account: {customer['account_id']}

INSTRUCTIONS:
- Be friendly, professional, and concise
- Keep responses to 1-2 sentences when possible
- Use the available tools to help the customer
- If you can't help with something, offer to transfer to a human

Add your specific instructions here..."""

# =============================================================================
# TOOLS - Define your agent's capabilities
# Each tool should be an async function decorated with @llm.function_tool()
# =============================================================================

@llm.function_tool()
async def example_lookup(query: str) -> str:
    """Look up information. Describe what this tool does."""
    # Add your logic here
    return f"Found information for: {query}"

@llm.function_tool()
async def example_action(item: str, quantity: int = 1) -> str:
    """Perform an action. Describe what this tool does."""
    # Add your logic here
    confirmation = f"ACT-{random.randint(1000, 9999)}"
    return f"Action completed: {quantity}x {item}. Confirmation: {confirmation}"

@llm.function_tool()
async def transfer_to_human(reason: str = "") -> str:
    """Transfer the call to a human representative"""
    return f"Connecting you to a team member. {f'Reason: {reason}. ' if reason else ''}Please hold."

# Add more tools as needed...

# =============================================================================
# AGENT ENTRYPOINT - Usually don't need to modify this much
# =============================================================================
async def entrypoint(ctx: JobContext):
    global CURRENT_CUSTOMER
    
    logger.info(f"Agent joining room: {ctx.room.name}")
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)
    participant = await ctx.wait_for_participant()
    
    # Extract phone number from participant identity
    phone = participant.identity.replace("sip_", "")
    logger.info(f"Caller phone: {phone}")
    
    # Look up customer or use default
    CURRENT_CUSTOMER = CUSTOMERS.get(phone, CUSTOMERS["default"])
    logger.info(f"Customer: {CURRENT_CUSTOMER['name']}")
    
    # Build agent with your configuration
    agent = Agent(
        stt=aws.STT(region=AWS_REGION),
        llm=aws.LLM(model=BEDROCK_MODEL, region=AWS_REGION),
        tts=aws.TTS(region=AWS_REGION),
        tools=[example_lookup, example_action, transfer_to_human],  # Add your tools here
        instructions=get_system_prompt(CURRENT_CUSTOMER),
        allow_interruptions=True,
        min_endpointing_delay=0.5,
    )
    
    session = AgentSession()
    await session.start(agent=agent, room=ctx.room)
    
    # Customize your greeting
    first_name = CURRENT_CUSTOMER['name'].split()[0]
    if first_name != "Valued":
        greeting = f"Hi {first_name}! This is {AGENT_NAME} from {BUSINESS_NAME}. How can I help you?"
    else:
        greeting = f"Hi! This is {AGENT_NAME} from {BUSINESS_NAME}. How can I help you today?"
    
    await session.say(greeting)

if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
