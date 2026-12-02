"""
Fargate worker: long-running processing for BIG files.

EventBridge starts this container once per big upload and passes
BUCKET and KEY as environment variables. The container does its job,
writes the result to DynamoDB, and then exits (the task stops by itself).
"""
import hashlib
import json
import mimetypes
import os
import subprocess
import tempfile
import time
from datetime import datetime, timezone
from urllib.parse import unquote_plus

import boto3

BUCKET = os.environ["BUCKET"]
KEY = unquote_plus(os.environ["KEY"])
TABLE_NAME = os.environ["TABLE_NAME"]

s3 = boto3.client("s3")
table = boto3.resource("dynamodb").Table(TABLE_NAME)

VIDEO_EXTS = {".mp4", ".mov", ".mkv", ".avi", ".webm"}


def now():
    return datetime.now(timezone.utc).isoformat()


def set_status(status, **extra):
    """Save progress so you can watch it change in DynamoDB."""
    item = {"file_key": KEY, "bucket": BUCKET, "status": status,
            "processed_by": "fargate", "updated_at": now(), **extra}
    table.put_item(Item=item)
    print("Status:", json.dumps(item))


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):  # read 1 MB at a time
            h.update(chunk)
    return h.hexdigest()


def video_info(path):
    """Use ffprobe to read duration, resolution and codec of a video."""
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-print_format", "json",
         "-show_format", "-show_streams", path],
        capture_output=True, text=True, check=True,
    )
    data = json.loads(out.stdout)
    video = next((s for s in data["streams"] if s.get("codec_type") == "video"), {})
    return {
        "duration_seconds": str(round(float(data["format"].get("duration", 0)), 2)),
        "width": video.get("width"),
        "height": video.get("height"),
        "codec": video.get("codec_name"),
    }


def main():
    started = time.time()
    set_status("PROCESSING")

    try:
        with tempfile.TemporaryDirectory() as tmp:
            local_path = os.path.join(tmp, os.path.basename(KEY))
            s3.download_file(BUCKET, KEY, local_path)  # streams to disk, not memory

            ext = os.path.splitext(KEY)[1].lower()
            result = {
                "size_bytes": os.path.getsize(local_path),
                "extension": ext or "none",
                "content_type": mimetypes.guess_type(KEY)[0] or "unknown",
                "sha256": sha256_of(local_path),
            }

            if ext in VIDEO_EXTS:
                result.update({k: v for k, v in video_info(local_path).items() if v is not None})

            result["duration_ms"] = int((time.time() - started) * 1000)
            set_status("DONE", processed_at=now(), **result)

    except Exception as e:  # record the failure so it is visible, then fail the task
        set_status("FAILED", error=str(e)[:500])
        raise


if __name__ == "__main__":
    main()
