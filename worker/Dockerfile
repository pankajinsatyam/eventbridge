FROM python:3.12-slim

# ffmpeg gives us ffprobe, used to read video details
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY worker.py .

# Run as a normal user, not root
RUN useradd --create-home appuser
USER appuser

CMD ["python", "worker.py"]
