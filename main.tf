terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.45"
    }
  }
}

locals {
  name        = var.name
  tags        = merge({ ManagedBy = "terraform", App = "reclaim" }, var.tags)
  cluster_arn = var.cluster_arn != null ? var.cluster_arn : aws_ecs_cluster.this[0].arn

  alb_subnet_ids = var.alb_subnet_ids != null ? var.alb_subnet_ids : var.subnet_ids

  td             = var.task_definition
  aws_region     = local.td.aws_region != null ? local.td.aws_region : data.aws_region.current.id
  container_port = local.td.container_port

  base_env = [
    { name = "NUKEUI_PORT", value = tostring(local.container_port) },
    { name = "NUKEUI_HOST", value = "0.0.0.0" },
    { name = "NUKEUI_DB_PATH", value = local.td.db_path },
    { name = "NUKEUI_LOG_LEVEL", value = local.td.log_level },
    { name = "AWS_DEFAULT_REGION", value = local.aws_region },
  ]

  merged_env = {
    for e in concat(local.base_env, local.td.environment) : e.name => e.value
  }
  final_env = [for k, v in local.merged_env : { name = k, value = v }]

  auth_secret = var.auth_token_secret_arn != null ? [
    { name = "NUKEUI_AUTH_TOKEN", valueFrom = var.auth_token_secret_arn }
  ] : []
  final_secrets = concat(local.auth_secret, local.td.secrets)

  container_definitions = concat(
    [
      {
        name      = "reclaim"
        image     = local.td.image
        essential = true
        portMappings = [
          { containerPort = local.container_port, protocol = "tcp" }
        ]
        environment = local.final_env
        secrets     = local.final_secrets
        mountPoints = var.enable_s3files ? [
          { sourceVolume = "reclaim-data", containerPath = "/data", readOnly = false }
        ] : []
        logConfiguration = {
          logDriver = "awslogs"
          options = {
            "awslogs-group"         = aws_cloudwatch_log_group.this.name
            "awslogs-region"        = local.aws_region
            "awslogs-stream-prefix" = "reclaim"
          }
        }
      }
    ],
    local.td.extra_containers
  )
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# ── Optional ECS cluster ──────────────────────────────────────────────────────

resource "aws_ecs_cluster" "this" {
  count = var.cluster_arn == null ? 1 : 0
  name  = local.name
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
  tags = local.tags
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  count              = var.cluster_arn == null ? 1 : 0
  cluster_name       = aws_ecs_cluster.this[0].name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
  }
}

# ── S3 bucket ─────────────────────────────────────────────────────────────────

resource "aws_s3_bucket" "data" {
  count         = var.enable_s3files ? 1 : 0
  bucket        = "${local.name}-data-${data.aws_caller_identity.current.account_id}"
  force_destroy = false
  tags          = merge(local.tags, { Purpose = "reclaim-s3files" })
}

resource "aws_s3_bucket_versioning" "data" {
  count = var.enable_s3files ? 1 : 0
  bucket = aws_s3_bucket.data[0].id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  count = var.enable_s3files ? 1 : 0
  bucket = aws_s3_bucket.data[0].id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "data" {
  count = var.enable_s3files ? 1 : 0
  bucket                  = aws_s3_bucket.data[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ── IAM role for S3 Files service ─────────────────────────────────────────────

resource "aws_iam_role" "s3files" {
  count = var.enable_s3files ? 1 : 0
  name = "${local.name}-s3files"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "AllowS3FilesAssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "elasticfilesystem.amazonaws.com"
      }
      Action = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
        }
        ArnLike = {
          "aws:SourceArn" = "arn:aws:s3files:${data.aws_region.current.id}:${data.aws_caller_identity.current.account_id}:file-system/*"
        }
      }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy" "s3files" {
  count = var.enable_s3files ? 1 : 0
  name = "${local.name}-s3files"
  role = aws_iam_role.s3files[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
        "s3:ListBucket", "s3:GetBucketLocation",
        "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts",
      ]
      Resource = [
        aws_s3_bucket.data[0].arn,
        "${aws_s3_bucket.data[0].arn}/*",
      ]
    }]
  })
}

# ── S3 Files filesystem ───────────────────────────────────────────────────────

resource "aws_s3files_file_system" "data" {
  count = var.enable_s3files ? 1 : 0
  bucket                = aws_s3_bucket.data[0].arn
  role_arn              = aws_iam_role.s3files[0].arn
  accept_bucket_warning = true
  tags                  = merge(local.tags, { Name = "${local.name}-data" })

  depends_on = [
    aws_s3_bucket_versioning.data,
    aws_iam_role_policy.s3files,
  ]
}

# One mount target per private subnet
resource "aws_s3files_mount_target" "data" {
  count           = var.enable_s3files ? length(var.subnet_ids) : 0
  file_system_id  = aws_s3files_file_system.data[0].id
  subnet_id       = var.subnet_ids[count.index]
  security_groups = [aws_security_group.task.id]
}

# ── IAM: execution role ───────────────────────────────────────────────────────

resource "aws_iam_role" "execution" {
  name = "${local.name}-ecs-execution"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "execution_managed" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "execution_secrets" {
  count = var.auth_token_secret_arn != null ? 1 : 0
  name  = "${local.name}-secrets"
  role  = aws_iam_role.execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [var.auth_token_secret_arn]
    }]
  })
}

# ── IAM: task role ────────────────────────────────────────────────────────────

resource "aws_iam_role" "task" {
  name = "${local.name}-ecs-task"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        ArnLike = {
          "aws:SourceArn" = "arn:aws:ecs:${data.aws_region.current.id}:${data.aws_caller_identity.current.account_id}:*"
        }
      }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy" "task_admin" {
  name = "${local.name}-admin"
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["*"]
      Resource = ["*"]
    }]
  })
}

resource "aws_iam_role_policy" "task_assume_role" {
  count = length(var.target_account_role_arns) > 0 ? 1 : 0
  name  = "${local.name}-assume-target-roles"
  role  = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sts:AssumeRole"]
      Resource = var.target_account_role_arns
    }]
  })
}

# ── CloudWatch log group ──────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${local.name}"
  retention_in_days = 30
  tags              = local.tags
}

# ── Security groups ───────────────────────────────────────────────────────────

resource "aws_security_group" "task" {
  name        = "${local.name}-task"
  description = "Reclaim ECS task"
  vpc_id      = var.vpc_id

  ingress {
    description     = "Reclaim UI from ALB"
    from_port       = local.container_port
    to_port         = local.container_port
    protocol        = "tcp"
    security_groups = var.create_alb ? [aws_security_group.alb[0].id] : []
    cidr_blocks     = var.create_alb ? [] : var.allowed_cidr_blocks
  }
  dynamic "ingress" {
    for_each = var.enable_s3files ? [1] : []
    content {
      description = "NFS for S3 Files mount"
      from_port   = 2049
      to_port     = 2049
      protocol    = "tcp"
      self        = true
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.tags, { Name = "${local.name}-task" })
}

# ── ECS task definition ───────────────────────────────────────────────────────

resource "aws_ecs_task_definition" "this" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = local.td.cpu
  memory                   = local.td.memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  dynamic "volume" {
    for_each = var.enable_s3files ? [1] : []
    content {
      name = "reclaim-data"
      s3files_volume_configuration {
        file_system_arn = aws_s3files_file_system.data[0].arn
        root_directory  = "/"
      }
    }
  }

  container_definitions = jsonencode(local.container_definitions)
  tags                  = local.tags
}

# ── ECS service ───────────────────────────────────────────────────────────────

resource "aws_ecs_service" "this" {
  name                              = local.name
  cluster                           = local.cluster_arn
  task_definition                   = aws_ecs_task_definition.this.arn
  desired_count                     = var.desired_count
  launch_type                       = "FARGATE"
  platform_version                  = "LATEST"
  health_check_grace_period_seconds = var.create_alb ? 30 : null
  force_new_deployment              = true

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = var.assign_public_ip
  }

  dynamic "load_balancer" {
    for_each = var.create_alb ? [1] : []
    content {
      target_group_arn = aws_lb_target_group.this[0].arn
      container_name   = "reclaim"
      container_port   = local.container_port
    }
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
  deployment_controller { type = "ECS" }

  tags = local.tags

  depends_on = [
    aws_iam_role_policy_attachment.execution_managed,
  ]
}

# ── Optional ALB ──────────────────────────────────────────────────────────────

resource "aws_security_group" "alb" {
  count       = var.create_alb ? 1 : 0
  name        = "${local.name}-alb"
  description = "Reclaim ALB"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.allowed_cidr_blocks
  }

  dynamic "ingress" {
    for_each = var.certificate_arn != null ? [1] : []
    content {
      from_port   = 443
      to_port     = 443
      protocol    = "tcp"
      cidr_blocks = var.allowed_cidr_blocks
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.tags, { Name = "${local.name}-alb" })
}

resource "aws_lb" "this" {
  count              = var.create_alb ? 1 : 0
  name               = local.name
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb[0].id]
  subnets            = local.alb_subnet_ids
  tags               = local.tags
}

resource "aws_lb_target_group" "this" {
  count       = var.create_alb ? 1 : 0
  name        = local.name
  port        = local.container_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    path                = "/api/v1/health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 30
    timeout             = 5
    matcher             = "200"
  }

  tags = local.tags
}

resource "aws_lb_listener" "http" {
  count             = var.create_alb ? 1 : 0
  load_balancer_arn = aws_lb.this[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = var.certificate_arn != null ? "redirect" : "forward"

    dynamic "redirect" {
      for_each = var.certificate_arn != null ? [1] : []
      content {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }

    dynamic "forward" {
      for_each = var.certificate_arn == null ? [1] : []
      content {
        target_group { arn = aws_lb_target_group.this[0].arn }
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = var.create_alb && var.certificate_arn != null ? 1 : 0
  load_balancer_arn = aws_lb.this[0].arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }
}
