variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "ap-south-1" # Mumbai
}

variable "project_name" {
  description = "Short name used in every resource name"
  type        = string
  default     = "file-pipeline"
}

variable "heavy_file_threshold_bytes" {
  description = "Files this size or bigger go to Fargate; smaller files go to Lambda"
  type        = number
  default     = 10485760 # 10 MB
}

variable "worker_image_tag" {
  description = "Tag of the Fargate worker image in ECR"
  type        = string
  default     = "latest"
}
