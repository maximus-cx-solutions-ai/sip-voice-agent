"""
Appointment Scheduling Agent

A voice AI agent for scheduling appointments. Manages bookings,
checks availability, sends reminders, and handles cancellations.

Features:
- Check available time slots
- Book, reschedule, and cancel appointments
- Send confirmation reminders
- Look up existing appointments by phone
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
# APPOINTMENT DATA
# =============================================================================
APPOINTMENTS = {
    "+19565984443": [
        {"id": "APT-001", "type": "Consultation", "date": "April 25, 2024", "time": "2:00 PM"},
    ],
    "+14029732385": [
        {"id": "APT-002", "type": "Follow-up", "date": "April 28, 2024", "time": "10:30 AM"},
    ],
}

# Available slots for the next 2 weeks
AVAILABLE_SLOTS = [
    "April 22 at 9:00 AM",
    "April 22 at 2:00 PM",
    "April 23 at 11:00 AM",
    "April 24 at 3:30 PM",
    "April 25 at 9:00 AM",
    "April 26 at 1:00 PM",
]

APPOINTMENT_TYPES = ["Consultation", "Follow-up", "New Patient", "Check-up", "Specialist Referral"]

# =============================================================================
# CONFIGURATION
# =============================================================================
AGENT_NAME = "Maya"
BUSINESS_NAME = "City Medical Center"
AWS_REGION = "us-west-2"
BEDROCK_MODEL = "us.anthropic.claude-sonnet-4-6"

CURRENT_PHONE = None

SYSTEM_PROMPT = f"""You are {AGENT_NAME}, a friendly scheduling assistant at {BUSINESS_NAME}.
You help patients book, reschedule, and manage their appointments.
Be warm, professional, and efficient. Confirm all details clearly.
If someone needs urgent medical help, tell them to call 911 or go to the ER.
This is a demo - help them directly without HIPAA verification."""

# =============================================================================
# TOOLS
# =============================================================================
@llm.function_tool()
async def check_my_appointments() -> str:
    """Check existing appointments for the caller"""
    appts = APPOINTMENTS.get(CURRENT_PHONE, [])
    if not appts:
        return "You don't have any upcoming appointments scheduled."
    
    result = "Your upcoming appointments: "
    for a in appts:
        result += f"{a['type']} on {a['date']} at {a['time']} (ID: {a['id']}). "
    return result

@llm.function_tool()
async def get_available_slots(appointment_type: str = "Consultation") -> str:
    """Get available appointment slots"""
    slots = random.sample(AVAILABLE_SLOTS, min(4, len(AVAILABLE_SLOTS)))
    return f"Available slots for {appointment_type}: " + ", ".join(slots)

@llm.function_tool()
async def book_appointment(appointment_type: str, date_time: str) -> str:
    """Book a new appointment"""
    appt_id = f"APT-{random.randint(100, 999)}"
    return f"Booked! {appointment_type} appointment confirmed for {date_time}. Confirmation number: {appt_id}. You'll receive a text reminder 24 hours before."

@llm.function_tool()
async def reschedule_appointment(appointment_id: str, new_date_time: str) -> str:
    """Reschedule an existing appointment"""
    return f"Appointment {appointment_id} has been rescheduled to {new_date_time}. You'll receive a confirmation text shortly."

@llm.function_tool()
async def cancel_appointment(appointment_id: str) -> str:
    """Cancel an existing appointment"""
    return f"Appointment {appointment_id} has been cancelled. Would you like to schedule a new appointment?"

@llm.function_tool()
async def send_reminder(method: str = "text") -> str:
    """Send appointment reminder via text or email"""
    return f"Reminder sent via {method}! You'll receive it within a few minutes."

@llm.function_tool()
async def speak_to_scheduling() -> str:
    """Transfer to scheduling department"""
    return "Connecting you to our scheduling team. Please hold for about 1 minute."

@llm.function_tool()
async def get_office_hours() -> str:
    """Get office hours and location"""
    return "We're open Monday through Friday 8 AM to 6 PM, Saturday 9 AM to 1 PM. Located at 123 Health Street, Suite 200."

# =============================================================================
# AGENT ENTRYPOINT
# =============================================================================
async def entrypoint(ctx: JobContext):
    global CURRENT_PHONE
    
    logger.info(f"Agent joining room: {ctx.room.name}")
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)
    participant = await ctx.wait_for_participant()
    
    CURRENT_PHONE = participant.identity.replace("sip_", "")
    logger.info(f"Caller phone: {CURRENT_PHONE}")
    
    # Check if caller has appointments
    has_appointments = CURRENT_PHONE in APPOINTMENTS
    
    agent = Agent(
        stt=aws.STT(region=AWS_REGION),
        llm=aws.LLM(model=BEDROCK_MODEL, region=AWS_REGION),
        tts=aws.TTS(region=AWS_REGION),
        tools=[check_my_appointments, get_available_slots, book_appointment,
               reschedule_appointment, cancel_appointment, send_reminder,
               speak_to_scheduling, get_office_hours],
        instructions=SYSTEM_PROMPT,
        allow_interruptions=True,
        min_endpointing_delay=0.5,
    )
    
    session = AgentSession()
    await session.start(agent=agent, room=ctx.room)
    
    if has_appointments:
        greeting = f"Hi! This is {AGENT_NAME} from {BUSINESS_NAME}. I see you have an upcoming appointment. How can I help you today?"
    else:
        greeting = f"Hi! This is {AGENT_NAME} from {BUSINESS_NAME}. Would you like to schedule an appointment?"
    
    await session.say(greeting)

if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
