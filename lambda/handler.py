"""
Lambda: quick metadata extraction for SMALL files.

EventBridge calls this with the S3 "Object Created" event.
We read the file, work out a few facts about it, and save them in DynamoDB.
"""
import hashlib
import json
import mimetypes
import os
from datetime import datetime, timezone
from urllib.parse import unquote_plus

import boto3

s3 = boto3.client("s3")
table = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])


def lambda_handler(event, context):
    print("Received event:", json.dumps(event))

    bucket = event["detail"]["bucket"]["name"]
    key = unquote_plus(event["detail"]["object"]["key"])
    size = event["detail"]["object"]["size"]

    obj = s3.get_object(Bucket=bucket, Key=key)
    body = obj["Body"].read()  # OK because this path only gets small files

    # S3 often stores a generic type, so guess from the file name in that case
    content_type = obj.get("ContentType", "")
    if content_type in ("", "binary/octet-stream", "application/octet-stream"):
        content_type = mimetypes.guess_type(key)[0] or "unknown"
    item = {
        "file_key": key,
        "bucket": bucket,
        "size_bytes": size,
        "content_type": content_type,
        "extension": os.path.splitext(key)[1].lower() or "none",
        "sha256": hashlib.sha256(body).hexdigest(),
        "processed_by": "lambda",
        "status": "DONE",
        "processed_at": datetime.now(timezone.utc).isoformat(),
    }

    # Small bonus for text files: count lines and words
    if content_type.startswith("text/") or item["extension"] in (".csv", ".json", ".txt", ".log"):
        text = body.decode("utf-8", errors="ignore")
        item["line_count"] = text.count("\n") + (1 if text and not text.endswith("\n") else 0)
        item["word_count"] = len(text.split())

    table.put_item(Item=item)
    print("Saved:", json.dumps(item))
    return {"status": "ok", "file_key": key}
