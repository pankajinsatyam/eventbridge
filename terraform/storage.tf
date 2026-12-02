# ---------- S3: where users upload files ----------
resource "aws_s3_bucket" "uploads" {
  bucket        = "${local.name}-uploads-${random_id.suffix.hex}"
  force_destroy = true # lets "terraform destroy" delete a non-empty bucket (fine for a demo)
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  bucket                  = aws_s3_bucket.uploads.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# This one switch makes S3 send ALL its events to EventBridge.
resource "aws_s3_bucket_notification" "to_eventbridge" {
  bucket      = aws_s3_bucket.uploads.id
  eventbridge = true
}

# ---------- DynamoDB: where we save file metadata ----------
resource "aws_dynamodb_table" "files" {
  name         = "${local.name}-files"
  billing_mode = "PAY_PER_REQUEST" # no capacity planning, pay per read/write
  hash_key     = "file_key"

  attribute {
    name = "file_key"
    type = "S"
  }
}
