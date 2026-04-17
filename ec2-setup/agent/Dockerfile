FROM python:3.12-slim
WORKDIR /app
RUN pip install --no-cache-dir livekit-agents livekit-plugins-aws
COPY *.py .
CMD ["python", "agent.py", "start"]
