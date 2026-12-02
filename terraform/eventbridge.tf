# ---------- EventBridge: the "traffic police" ----------
# S3 sends an "Object Created" event for every upload.
# Two rules look at the file SIZE and send it one of two ways:
#   small file  -> Lambda
#   big file    -> ECS Fargate task

# Rule 1: small files (under the threshold) -> Lambda
resource "aws_cloudwatch_event_rule" "small_files" {
  name        = "${local.name}-small-files"
  description = "Uploads under the size threshold go to Lambda"
  event_pattern = jsonencode({
    source        = ["aws.s3"]
    "detail-type" = ["Object Created"]
    detail = {
      bucket = { name = [aws_s3_bucket.uploads.bucket] }
      object = {
        key  = [{ prefix = "uploads/" }]
        size = [{ numeric = ["<", var.heavy_file_threshold_bytes] }]
      }
    }
  })
}

resource "aws_cloudwatch_event_target" "to_lambda" {
  rule = aws_cloudwatch_event_rule.small_files.name
  arn  = aws_lambda_function.metadata.arn

  retry_policy {
    maximum_retry_attempts       = 3
    maximum_event_age_in_seconds = 3600
  }
}

# Rule 2: big files (at or over the threshold) -> Fargate
resource "aws_cloudwatch_event_rule" "big_files" {
  name        = "${local.name}-big-files"
  description = "Uploads at or over the size threshold go to ECS Fargate"
  event_pattern = jsonencode({
    source        = ["aws.s3"]
    "detail-type" = ["Object Created"]
    detail = {
      bucket = { name = [aws_s3_bucket.uploads.bucket] }
      object = {
        key  = [{ prefix = "uploads/" }]
        size = [{ numeric = [">=", var.heavy_file_threshold_bytes] }]
      }
    }
  })
}

# EventBridge needs permission to start ECS tasks
resource "aws_iam_role" "eventbridge_ecs" {
  name = "${local.name}-eventbridge-ecs-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "eventbridge_ecs" {
  name = "run-worker-task"
  role = aws_iam_role.eventbridge_ecs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "ecs:RunTask"
        Resource  = "${aws_ecs_task_definition.worker.arn_without_revision}:*"
        Condition = { ArnLike = { "ecs:cluster" = aws_ecs_cluster.main.arn } }
      },
      {
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = [aws_iam_role.task_execution.arn, aws_iam_role.task.arn]
      }
    ]
  })
}

resource "aws_cloudwatch_event_target" "to_fargate" {
  rule     = aws_cloudwatch_event_rule.big_files.name
  arn      = aws_ecs_cluster.main.arn
  role_arn = aws_iam_role.eventbridge_ecs.arn

  ecs_target {
    task_definition_arn = aws_ecs_task_definition.worker.arn
    launch_type         = "FARGATE"
    task_count          = 1

    network_configuration {
      subnets          = data.aws_subnets.default.ids
      security_groups  = [aws_security_group.worker.id]
      assign_public_ip = true # default VPC has no NAT, so the task needs a public IP to reach ECR/S3
    }
  }

  # Pull bucket + key out of the S3 event and hand them to the container as env vars
  input_transformer {
    input_paths = {
      bucket = "$.detail.bucket.name"
      key    = "$.detail.object.key"
    }
    input_template = <<-EOT
      {
        "containerOverrides": [{
          "name": "worker",
          "environment": [
            { "name": "BUCKET", "value": <bucket> },
            { "name": "KEY",    "value": <key> }
          ]
        }]
      }
    EOT
  }

  retry_policy {
    maximum_retry_attempts       = 3
    maximum_event_age_in_seconds = 3600
  }
}
