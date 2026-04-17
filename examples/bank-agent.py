"""
Bank Customer Service Agent

A voice AI agent for banking services. Identifies callers by phone number
and provides personalized service with pre-loaded account information.

Features:
- Caller ID-based customer lookup
- Pre-loaded account data (no tool calls for basic info)
- Balance inquiries, transfers, payments
- Lost card reporting
- Human transfer capability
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
# CUSTOMER DATABASE
# Add your customers here, keyed by phone number (E.164 format)
# =============================================================================
CUSTOMERS = {
    "+19565984443": {
        "name": "Eduardo Salinas",
        "member_since": "2019",
        "checking": {"balance": 4250.67, "number": "7823904521"},
        "savings": {"balance": 12840.33, "number": "5519008832"},
        "credit": {"balance": -1245.00, "limit": 5000, "number": "4400123344"},
        "transactions": [
            {"date": "Apr 17", "desc": "Amazon", "amount": -89.99},
            {"date": "Apr 16", "desc": "Payroll Deposit", "amount": 2450.00},
            {"date": "Apr 15", "desc": "Starbucks", "amount": -6.75},
            {"date": "Apr 14", "desc": "Electric Bill", "amount": -142.30},
            {"date": "Apr 12", "desc": "Venmo Transfer", "amount": -50.00},
        ],
        "alerts": ["Credit card payment due in 5 days"],
    },
    "+14029732385": {
        "name": "Chad Hendren",
        "member_since": "2021",
        "checking": {"balance": 8732.15, "number": "9988776655"},
        "savings": {"balance": 25400.00, "number": "1122334455"},
        "credit": {"balance": -320.50, "limit": 10000, "number": "5566778899"},
        "transactions": [
            {"date": "Apr 17", "desc": "Tesla Supercharger", "amount": -45.00},
            {"date": "Apr 16", "desc": "Direct Deposit", "amount": 3200.00},
            {"date": "Apr 15", "desc": "Whole Foods", "amount": -127.83},
            {"date": "Apr 14", "desc": "Netflix", "amount": -15.99},
            {"date": "Apr 13", "desc": "Gas Station", "amount": -52.40},
        ],
        "alerts": [],
    },
    "default": {
        "name": "Valued Customer",
        "member_since": "2020",
        "checking": {"balance": 1500.00, "number": "1234567890"},
        "savings": {"balance": 3000.00, "number": "0987654321"},
        "credit": {"balance": -500.00, "limit": 2000, "number": "1122334455"},
        "transactions": [
            {"date": "Apr 17", "desc": "Grocery Store", "amount": -65.43},
            {"date": "Apr 15", "desc": "Direct Deposit", "amount": 1800.00},
        ],
        "alerts": [],
    }
}

# =============================================================================
# CONFIGURATION
# =============================================================================
AGENT_NAME = "Clarissa"
BUSINESS_NAME = "First National Bank"
AWS_REGION = "us-west-2"
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"  # Change to your approved model

CURRENT_CUSTOMER = None

def get_customer_prompt(customer):
    """Build the system prompt with pre-loaded customer data."""
    txn_str = ", ".join([f"{t['date']} {t['desc']} ${t['amount']}" for t in customer['transactions']])
    alerts_str = ", ".join(customer.get('alerts', [])) or "None"
    
    return f"""You are {AGENT_NAME}, a friendly banker at {BUSINESS_NAME}.

CUSTOMER ON THE LINE (from caller ID):
- Name: {customer['name']}
- Member since: {customer['member_since']}
- Checking: ${customer['checking']['balance']:,.2f} (account {customer['checking']['number']})
- Savings: ${customer['savings']['balance']:,.2f} (account {customer['savings']['number']})
- Credit Card: ${abs(customer['credit']['balance']):,.2f} owed of ${customer['credit']['limit']:,} limit (account {customer['credit']['number']})
- Recent transactions: {txn_str}
- Alerts: {alerts_str}

You already have all their info - no need to look anything up for basic questions.
Be conversational and warm. Keep responses concise.
Use tools only for ACTIONS like transfers or payments, not for info you already have.
This is a demo - help them directly without verification."""

# =============================================================================
# TOOLS (for actions only - info is pre-loaded in prompt)
# =============================================================================
@llm.function_tool()
async def transfer_money(from_account: str, to_account: str, amount: float) -> str:
    """Transfer money between accounts"""
    return f"Done! Moved ${amount:.2f} from {from_account} to {to_account}. Confirmation: TRX{random.randint(100000,999999)}"

@llm.function_tool()
async def pay_credit_card(amount: float) -> str:
    """Pay credit card bill from checking"""
    new_bal = abs(CURRENT_CUSTOMER['credit']['balance']) - amount
    return f"Payment of ${amount:.2f} scheduled for today. New balance will be ${new_bal:.2f}"

@llm.function_tool()
async def report_lost_card(card_type: str = "debit") -> str:
    """Report a lost or stolen card"""
    return f"Your {card_type} card is now LOCKED. New card shipping in 3-5 days. Virtual card available in the app."

@llm.function_tool()
async def set_up_direct_deposit() -> str:
    """Get routing and account numbers for direct deposit setup"""
    return f"Routing: 021000021. Checking: {CURRENT_CUSTOMER['checking']['number']}. I can email these details too."

@llm.function_tool()
async def schedule_callback(time_preference: str) -> str:
    """Schedule a callback from a specialist"""
    return f"Got it! A specialist will call you back {time_preference}. Is this number good to reach you?"

@llm.function_tool()
async def speak_to_human() -> str:
    """Transfer to a human representative"""
    return "Connecting you to a specialist now. Wait time is about 2 minutes."

# =============================================================================
# AGENT ENTRYPOINT
# =============================================================================
async def entrypoint(ctx: JobContext):
    global CURRENT_CUSTOMER
    
    logger.info(f"Agent joining room: {ctx.room.name}")
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)
    participant = await ctx.wait_for_participant()
    
    # Extract phone number from participant identity (format: sip_+19565984443)
    phone = participant.identity.replace("sip_", "")
    logger.info(f"Caller phone: {phone}")
    
    # Look up customer
    CURRENT_CUSTOMER = CUSTOMERS.get(phone, CUSTOMERS["default"])
    logger.info(f"Customer: {CURRENT_CUSTOMER['name']}")
    
    # Build prompt with pre-loaded customer data
    prompt = get_customer_prompt(CURRENT_CUSTOMER)
    
    agent = Agent(
        stt=aws.STT(region=AWS_REGION),
        llm=aws.LLM(model=BEDROCK_MODEL, region=AWS_REGION),
        tts=aws.TTS(region=AWS_REGION),
        tools=[transfer_money, pay_credit_card, report_lost_card, 
               set_up_direct_deposit, schedule_callback, speak_to_human],
        instructions=prompt,
        allow_interruptions=True,
        min_endpointing_delay=0.5,
    )
    
    session = AgentSession()
    await session.start(agent=agent, room=ctx.room)
    
    # Personalized greeting
    first_name = CURRENT_CUSTOMER['name'].split()[0]
    if first_name != "Valued":
        greeting = f"Hi, this is {AGENT_NAME} from {BUSINESS_NAME}. Am I speaking with {first_name}?"
    else:
        greeting = f"Hi there! This is {AGENT_NAME} from {BUSINESS_NAME}. How can I help you?"
    
    logger.info(f"Greeting: {greeting}")
    await session.say(greeting)

if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
