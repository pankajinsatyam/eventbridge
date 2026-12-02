output "upload_bucket" {
  value = aws_s3_bucket.uploads.bucket
}

output "dynamodb_table" {
  value = aws_dynamodb_table.files.name
}

output "ecr_repository_url" {
  value = aws_ecr_repository.worker.repository_url
}

output "ecs_cluster" {
  value = aws_ecs_cluster.main.name
}

output "heavy_file_threshold_bytes" {
  value = var.heavy_file_threshold_bytes
}
