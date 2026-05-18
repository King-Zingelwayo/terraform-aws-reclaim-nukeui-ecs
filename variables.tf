variable "name" {
  description = "Name prefix for all resources."
  type        = string
  default     = "reclaim"
}

# ── Networking ────────────────────────────────────────────────────────────────

variable "vpc_id" {
  description = "VPC to deploy into."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for ECS tasks and EFS mount targets."
  type        = list(string)
}

variable "assign_public_ip" {
  description = "Assign a public IP to the Fargate task."
  type        = bool
  default     = false
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to reach the Reclaim UI (or ALB)."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# ── ECS ───────────────────────────────────────────────────────────────────────

variable "cluster_arn" {
  description = "Existing ECS cluster ARN. If null a new cluster is created."
  type        = string
  default     = null
}

variable "desired_count" {
  description = "Number of task replicas."
  type        = number
  default     = 1
}

# ── Task definition ───────────────────────────────────────────────────────────

variable "task_definition" {
  description = "Task definition configuration. image is required; all other fields have defaults."
  type = object({
    image          = string
    cpu            = optional(number, 512)
    memory         = optional(number, 1024)
    container_port = optional(number, 8080)
    log_level      = optional(string, "info")
    aws_region     = optional(string, null)
    db_path        = optional(string, "/data/reclaim.db")

    environment = optional(list(object({
      name  = string
      value = string
    })), [])

    secrets = optional(list(object({
      name      = string
      valueFrom = string
    })), [])

    extra_containers = optional(list(any), [])
  })
}

# ── Auth ──────────────────────────────────────────────────────────────────────

variable "auth_token_secret_arn" {
  description = "Secrets Manager ARN for NUKEUI_AUTH_TOKEN. Null = no auth."
  type        = string
  default     = null
}

# ── Target account roles ──────────────────────────────────────────────────────

variable "target_account_role_arns" {
  description = "IAM role ARNs in target accounts the task role may assume."
  type        = list(string)
  default     = []
}

# ── Load balancer ─────────────────────────────────────────────────────────────

# ── Storage ───────────────────────────────────────────────────────────────────

variable "enable_s3files" {
  description = "Mount an S3 Files filesystem at /data for persistent DB storage. Set to false to use ephemeral Fargate storage (data lost on task restart)."
  type        = bool
  default     = true
}

variable "create_alb" {
  description = "Create an ALB in front of the service."
  type        = bool
  default     = false
}

variable "alb_subnet_ids" {
  description = "Public subnet IDs for the ALB. Defaults to subnet_ids when null."
  type        = list(string)
  default     = null
}

variable "certificate_arn" {
  description = "ACM certificate ARN for HTTPS on the ALB."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
