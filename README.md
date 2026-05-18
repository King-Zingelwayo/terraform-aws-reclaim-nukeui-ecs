# reclaim-ecs Terraform module

This module deploys the Reclaim ECS service into an existing VPC.
It can optionally create an Application Load Balancer, use AWS S3 Files for persistent SQLite storage, and assume target account roles for running aws-nuke via the embedded Reclaim container.

## What this module deploys

- ECS cluster (optional, if `cluster_arn` is not provided)
- ECS task definition and service
- CloudWatch log group
- IAM execution role and task role
- Optional S3 bucket + S3 Files filesystem + mount targets for `/data`
- Optional ALB with HTTPS support when `create_alb = true`

## Usage

> Published Terraform Registry source: `registry.terraform.io/indlovucloud/reclaim-ecs/aws`

### Minimal example with Docker Hub image

```hcl
module "reclaim" {
  source = "../../modules/reclaim-ecs"

  name = "reclaim"

  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids

  task_definition = {
    image      = "docker.io/indlovucloud/reclaim:latest"
    cpu        = 512
    memory     = 1024
    container_port = 8080
    log_level  = "info"
    aws_region = var.aws_region

    environment = [
      { name = "AWS_SDK_LOAD_CONFIG", value = "1" },
      { name = "AWS_SHARED_CREDENTIALS_FILE", value = "/home/nonroot/.aws/credentials" },
      { name = "AWS_CONFIG_FILE", value = "/home/nonroot/.aws/config" },
    ]
  }

  target_account_role_arns = [
    "arn:aws:iam::111111111111:role/NukeTargetRole",
  ]
}
```

### Example with persistent storage (`enable_s3files = true`)

This is the recommended configuration for production because it stores the SQLite database in a durable S3-backed filesystem.

```hcl
module "reclaim" {
  source = "../../modules/reclaim-ecs"

  name = "reclaim"

  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids

  enable_s3files = true
  create_alb     = true
  alb_subnet_ids = var.public_subnet_ids
  certificate_arn = var.certificate_arn

  task_definition = {
    image      = "docker.io/indlovucloud/reclaim:latest"
    cpu        = 512
    memory     = 1024
    container_port = 8080
    log_level  = "info"
    aws_region = var.aws_region
  }

  auth_token_secret_arn    = var.auth_token_secret_arn
  target_account_role_arns = var.target_account_role_arns
  allowed_cidr_blocks      = ["203.0.113.0/24"]
  tags                     = { Project = "reclaim" }
}
```

### Example with ephemeral storage (`enable_s3files = false`)

Use this when you are testing or do not need persistence across task restarts. Note that the SQLite database is stored inside the task container and is lost when the task is replaced.

```hcl
module "reclaim" {
  source = "../../modules/reclaim-ecs"

  name = "reclaim"

  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids

  enable_s3files = false
  create_alb     = true
  alb_subnet_ids = var.public_subnet_ids
  certificate_arn = var.certificate_arn

  task_definition = {
    image      = "docker.io/indlovucloud/reclaim:latest"
    cpu        = 512
    memory     = 1024
    container_port = 8080
    log_level  = "info"
    aws_region = var.aws_region
  }

  auth_token_secret_arn    = var.auth_token_secret_arn
  target_account_role_arns = var.target_account_role_arns
  allowed_cidr_blocks      = ["203.0.113.0/24"]
  tags                     = { Project = "reclaim" }
}
```

## Key variables

- `vpc_id` — required. VPC where ECS and mount targets are deployed.
- `subnet_ids` — required. Private subnet IDs used by ECS and S3 Files mount targets.
- `task_definition.image` — required. Docker image URI to run as the Reclaim container.
- `enable_s3files` — optional, default `true`. When `true`, creates the S3 Files filesystem and persists `/data`.
- `create_alb` — optional, default `false`. When `true`, creates an ALB in front of the service.
- `auth_token_secret_arn` — optional. Secrets Manager ARN for `NUKEUI_AUTH_TOKEN`.
- `target_account_role_arns` — optional list of role ARNs that Reclaim can assume in target AWS accounts.

## Important notes

- When `enable_s3files = true`, the module creates an S3 bucket, enables versioning, and provisions an S3 Files filesystem with mount targets in each private subnet.
- When `enable_s3files = false`, the database is ephemeral and will disappear when the task restarts.
- Use a Docker Hub image like `docker.io/indlovucloud/reclaim:latest` or any compatible image containing Reclaim and embedded aws-nuke.
- If you set `create_alb = true`, provide `alb_subnet_ids` and `certificate_arn` for HTTPS.

## Outputs

The module exposes useful outputs, such as:

- `service_name`
- `cluster_arn`
- `task_definition_arn`
- `task_role_arn`
- `execution_role_arn`
- `s3files_file_system_arn`
- `s3_bucket_name`
- `alb_dns_name`
- `target_account_trust_policy_snippet`

Use these outputs for deployment automation, trust policy configuration, and health-check validation.
