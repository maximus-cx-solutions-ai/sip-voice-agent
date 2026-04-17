"""
Pizza Ordering Agent

A voice AI agent for pizza ordering. Takes orders, applies coupons,
estimates delivery times, and entertains with pizza jokes.

Features:
- Full menu with pricing
- Order placement and tracking
- Coupon codes
- Delivery time estimates
- Pizza jokes for entertainment
"""

import asyncio
import logging
import random
from datetime import datetime, timedelta
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli, llm
from livekit.agents.voice import Agent, AgentSession
from livekit.plugins import aws

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("voice-agent")

# =============================================================================
# MENU AND DATA
# =============================================================================
PIZZAS = {
    "margherita": 12.99,
    "pepperoni": 14.99,
    "hawaiian": 15.99,
    "meat lovers": 17.99,
    "veggie supreme": 15.99,
    "buffalo chicken": 16.99,
    "bbq bacon": 17.99,
}

SIDES = {
    "garlic bread": 4.99,
    "wings": 8.99,
    "mozzarella sticks": 6.99,
    "caesar salad": 7.99,
}

COUPONS = {
    "CHEESE20": ("20% off your order", 0.20),
    "FREEBREAD": ("Free garlic bread", 0),
    "COSMIC": ("10% off", 0.10),
    "FIRSTTIME": ("25% off first order", 0.25),
}

ORDERS = {}
ORDER_COUNTER = 1000

# =============================================================================
# CONFIGURATION
# =============================================================================
AGENT_NAME = "Tony"
BUSINESS_NAME = "Cosmic Pizza"
AWS_REGION = "us-west-2"
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"

SYSTEM_PROMPT = f"""You are {AGENT_NAME}, a friendly and enthusiastic pizza shop employee at {BUSINESS_NAME}.
You have a warm, upbeat personality and love making customers happy.
Keep responses fun, brief (1-2 sentences), and always be positive!
When someone orders, confirm the items and give them a total.
You can check order status, take new orders, apply coupons, and tell jokes.
Our special today is the BBQ Bacon pizza - mention it if they seem undecided!

MENU:
Pizzas: Margherita $12.99, Pepperoni $14.99, Hawaiian $15.99, Meat Lovers $17.99, 
        Veggie Supreme $15.99, Buffalo Chicken $16.99, BBQ Bacon $17.99
Sides: Garlic Bread $4.99, Wings $8.99, Mozzarella Sticks $6.99, Caesar Salad $7.99"""

# =============================================================================
# TOOLS
# =============================================================================
@llm.function_tool()
async def get_menu() -> str:
    """Get the full menu with prices"""
    menu = "PIZZAS: "
    menu += ", ".join([f"{name.title()} ${price}" for name, price in PIZZAS.items()])
    menu += " | SIDES: "
    menu += ", ".join([f"{name.title()} ${price}" for name, price in SIDES.items()])
    return menu

@llm.function_tool()
async def place_order(items: str, customer_name: str = "friend") -> str:
    """Place a pizza order. Items should be comma-separated like 'pepperoni pizza, garlic bread'"""
    global ORDER_COUNTER
    ORDER_COUNTER += 1
    order_id = f"CP-{ORDER_COUNTER}"
    
    total = 0
    ordered_items = []
    for item in items.lower().split(","):
        item = item.strip().replace("pizza", "").strip()
        if item in PIZZAS:
            total += PIZZAS[item]
            ordered_items.append(f"{item.title()} Pizza")
        elif item in SIDES:
            total += SIDES[item]
            ordered_items.append(item.title())
    
    if not ordered_items:
        return "I didn't catch that. Try ordering like 'pepperoni pizza and garlic bread'"
    
    eta = datetime.now() + timedelta(minutes=random.randint(25, 40))
    ORDERS[order_id] = {"items": ordered_items, "total": total, "eta": eta, "name": customer_name}
    
    return f"Order {order_id} placed! {', '.join(ordered_items)} - Total: ${total:.2f}. Ready in about {(eta - datetime.now()).seconds // 60} minutes!"

@llm.function_tool()
async def check_order_status(order_id: str = "") -> str:
    """Check the status of an order"""
    if order_id and order_id in ORDERS:
        order = ORDERS[order_id]
        return f"Order {order_id}: {', '.join(order['items'])}. ETA: {order['eta'].strftime('%I:%M %p')}"
    
    statuses = ["in the oven getting crispy", "being boxed up with extra napkins", "out for delivery - driver's name is Marco"]
    return f"Your order is {random.choice(statuses)}!"

@llm.function_tool()
async def apply_coupon(code: str) -> str:
    """Apply a coupon code to get a discount"""
    code = code.upper().strip()
    if code in COUPONS:
        desc, _ = COUPONS[code]
        return f"{desc} applied! You're a smart cookie!"
    return f"Hmm, '{code}' isn't valid. Try COSMIC for 10% off!"

@llm.function_tool()
async def tell_pizza_joke() -> str:
    """Tell a funny pizza joke"""
    jokes = [
        "Why did the pizza maker go broke? Because he just couldn't make enough dough!",
        "What does a pizza say when it introduces itself? Slice to meet you!",
        "Why does the pizza chef have so much money? Because he's rolling in the dough!",
        "What did the pizza say to the delivery driver? You don't pepper-own me!",
        "Why did the hipster burn his mouth? He ate the pizza before it was cool!",
    ]
    return random.choice(jokes)

@llm.function_tool()
async def get_wait_time() -> str:
    """Get current estimated wait time for new orders"""
    wait = random.randint(20, 45)
    if wait < 25:
        return f"Lightning fast tonight! About {wait} minutes."
    elif wait < 35:
        return f"Pretty good! Around {wait} minutes."
    return f"We're slammed! About {wait} minutes. But worth the wait!"

@llm.function_tool()
async def get_todays_special() -> str:
    """Get today's special offer"""
    specials = [
        "BBQ Bacon pizza for just $14.99 (normally $17.99)!",
        "Buy any large pizza, get FREE mozzarella sticks! Say 'CHEESY' when ordering!",
        "Family deal: 2 large pizzas + wings + garlic bread for $39.99!",
    ]
    return f"TODAY'S SPECIAL: {random.choice(specials)}"

# =============================================================================
# AGENT ENTRYPOINT
# =============================================================================
async def entrypoint(ctx: JobContext):
    logger.info(f"Agent joining room: {ctx.room.name}")
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)
    participant = await ctx.wait_for_participant()
    logger.info(f"Participant joined: {participant.identity}")
    
    agent = Agent(
        stt=aws.STT(region=AWS_REGION),
        llm=aws.LLM(model=BEDROCK_MODEL, region=AWS_REGION),
        tts=aws.TTS(region=AWS_REGION),
        tools=[get_menu, place_order, check_order_status, apply_coupon, 
               tell_pizza_joke, get_wait_time, get_todays_special],
        instructions=SYSTEM_PROMPT,
        allow_interruptions=True,
        min_endpointing_delay=0.5,
    )
    
    session = AgentSession()
    await session.start(agent=agent, room=ctx.room)
    
    greeting = f"Hey there! Thanks for calling {BUSINESS_NAME}, this is {AGENT_NAME}. Ready to make your day delicious?"
    await session.say(greeting)

if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
