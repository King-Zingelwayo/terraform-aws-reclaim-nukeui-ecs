output "service_name" {
  description = "ECS service name."
  value       = aws_ecs_service.this.name
}

output "cluster_arn" {
  description = "ECS cluster ARN."
  value       = local.cluster_arn
}

output "task_definition_arn" {
  description = "Latest task definition ARN."
  value       = aws_ecs_task_definition.this.arn
}

output "task_role_arn" {
  description = "IAM role ARN assumed by the running task."
  value       = aws_iam_role.task.arn
}

output "execution_role_arn" {
  description = "ECS task execution role ARN."
  value       = aws_iam_role.execution.arn
}

output "s3files_file_system_arn" {
  description = "S3 Files filesystem ARN mounted at /data (null if enable_s3files = false)."
  value       = var.enable_s3files ? aws_s3files_file_system.data[0].arn : null
}

output "s3_bucket_name" {
  description = "S3 bucket backing the S3 Files filesystem (null if enable_s3files = false)."
  value       = var.enable_s3files ? aws_s3_bucket.data[0].bucket : null
}

output "log_group_name" {
  description = "CloudWatch log group name."
  value       = aws_cloudwatch_log_group.this.name
}

output "security_group_id" {
  description = "Security group attached to the ECS task."
  value       = aws_security_group.task.id
}

output "alb_dns_name" {
  description = "ALB DNS name (null if create_alb = false)."
  value       = var.create_alb ? aws_lb.this[0].dns_name : null
}

output "alb_arn" {
  description = "ALB ARN (null if create_alb = false)."
  value       = var.create_alb ? aws_lb.this[0].arn : null
}

output "vpc_id" {
  description = "VPC ID used by the deployment."
  value       = var.vpc_id
}

output "subnet_ids" {
  description = "Subnet IDs used by the ECS service."
  value       = var.subnet_ids
}

output "target_account_trust_policy_snippet" {
  description = "JSON snippet to add to target account role trust policies."
  value = jsonencode({
    Effect    = "Allow"
    Principal = { AWS = aws_iam_role.task.arn }
    Action    = "sts:AssumeRole"
  })
}
