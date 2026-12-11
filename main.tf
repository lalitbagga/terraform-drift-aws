
# IAM Role for CodeBuild
resource "aws_iam_role" "codebuild" {
  name = "terraform-drift-codebuild"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "codebuild.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "codebuild" {
  name = "terraform-drift-codebuild"
  role = aws_iam_role.codebuild.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Read the Three-Tier Terraform state from S3
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket",
        ]
        Resource = [
          "arn:aws:s3:::three-tier-tf-state-us-east-2",
          "arn:aws:s3:::three-tier-tf-state-us-east-2/*",
        ]
      },
      {
        # Take and release the state lock during plan. The state itself stays read only.
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:DeleteObject",
        ]
        Resource = "arn:aws:s3:::three-tier-tf-state-us-east-2/three-tier/terraform.tfstate.tflock"
      },
      {
        # CloudWatch Logs permissions
        Effect = "Allow"
        Action = [
          "logs:*",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
      },
      {
        # SSM parameters
        Effect = "Allow"
        Action = [
          "ssm:*",
        ]
        Resource = "*"
      },
      {
        # IAM read permissions (for terraform plan)
        Effect = "Allow"
        Action = [
          "iam:Get*",
          "iam:List*",
          "iam:PassRole",
        ]
        Resource = "*"
      },
      {
        # EC2 read permissions
        Effect = "Allow"
        Action = [
          "ec2:Describe*",
        ]
        Resource = "*"
      },
      {
        # ECR read permissions
        Effect = "Allow"
        Action = [
          "ecr:Describe*",
          "ecr:Get*",
          "ecr:List*",
        ]
        Resource = "*"
      },
      {
        # ECS read permissions
        Effect = "Allow"
        Action = [
          "ecs:Describe*",
          "ecs:List*",
        ]
        Resource = "*"
      },
      {
        # RDS read permissions
        Effect = "Allow"
        Action = [
          "rds:Describe*",
          "rds:List*",
        ]
        Resource = "*"
      },
      {
        # ELB read permissions
        Effect = "Allow"
        Action = [
          "elasticloadbalancing:Describe*",
        ]
        Resource = "*"
      },
      {
        # CloudFront read permissions
        Effect = "Allow"
        Action = [
          "cloudfront:Get*",
          "cloudfront:Describe*",
          "cloudfront:List*",
        ]
        Resource = "*"
      },
      {
        # Lambda read permissions
        Effect = "Allow"
        Action = [
          "lambda:Get*",
          "lambda:List*",
        ]
        Resource = "*"
      },
      {
        # S3 bucket policy read permissions
        Effect = "Allow"
        Action = [
          "s3:GetBucketPolicy",
          "s3:GetBucketAcl",
          "s3:GetBucketCors",
          "s3:GetBucketLocation",
          "s3:GetBucketLogging",
          "s3:GetBucketTagging",
          "s3:GetBucketVersioning",
          "s3:GetBucketWebsite",
          "s3:GetLifecycleConfiguration",
          "s3:GetReplicationConfiguration",
          "s3:GetEncryptionConfiguration",
          "s3:GetBucketPublicAccessBlock",
        ]
        Resource = "arn:aws:s3:::*"
      },
      {
        # Cognito read permissions
        Effect = "Allow"
        Action = [
          "cognito-idp:Describe*",
          "cognito-idp:Get*",
          "cognito-idp:List*",
        ]
        Resource = "*"
      },
      {
        # Publish drift alerts to SNS
        Effect = "Allow"
        Action = [
          "sns:Publish",
        ]
        Resource = aws_sns_topic.drift.arn
      },
    ]
  })
}

# CodeBuild Project 
resource "aws_codebuild_project" "drift" {
  name          = "terraform-drift"
  description   = "Runs terraform plan against Three-Tier-Infra to detect drift"
  build_timeout = 10
  service_role  = aws_iam_role.codebuild.arn

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"

    environment_variable {
      name  = "SNS_TOPIC_ARN"
      value = aws_sns_topic.drift.arn
    }
  }



  source {
    type      = "NO_SOURCE"
    buildspec = file("${path.module}/buildspec.yml")
  }

  logs_config {
    cloudwatch_logs {
      group_name = "/codebuild/terraform-drift"
    }
  }
}

#SNS topic 
resource "aws_sns_topic" "drift" {
  name = "terraform-drift-alerts"
}

resource "aws_sns_topic_subscription" "drift" {
  topic_arn = aws_sns_topic.drift.arn
  protocol  = "email"
  endpoint  = var.alert_email
}


resource "aws_sqs_queue" "drift_audit" {
  name = "terraform-drift-audit"
}

resource "aws_sns_topic_subscription" "sqs" {
  topic_arn = aws_sns_topic.drift.arn
  protocol  = "sqs"
  endpoint  = aws_sqs_queue.drift_audit.arn
}

resource "aws_sqs_queue_policy" "drift_audit" {
  queue_url = aws_sqs_queue.drift_audit.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "sns.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.drift_audit.arn
      Condition = {
        ArnEquals = {
          "aws:SourceArn" = aws_sns_topic.drift.arn
        }
      }
    }]
  })
}

# ── Severity Classifier Lambda ─────────────────────────────────────────────────
resource "aws_iam_role" "lambda" {
  name = "terraform-drift-severity-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "lambda" {
  name = "terraform-drift-severity-lambda"
  role = aws_iam_role.lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
        }, {
        Effect = "Allow"
        Action = [
          "codebuild:StartBuild",
        ]
        Resource = aws_codebuild_project.remediation.arn
        }, {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:GetItem",
          "dynamodb:Query",
          "dynamodb:Scan",
        ]
        Resource = aws_dynamodb_table.drift_events.arn
      }
    ]
  })
}

data "archive_file" "severity_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/severity_classifier.py"
  output_path = "${path.module}/lambda/severity_classifier.zip"
}

resource "aws_lambda_function" "severity" {
  function_name = "terraform-drift-severity"
  filename      = data.archive_file.severity_lambda.output_path
  handler       = "severity_classifier.lambda_handler"
  runtime       = "python3.12"
  role          = aws_iam_role.lambda.arn
  timeout       = 30

  source_code_hash = data.archive_file.severity_lambda.output_base64sha256

  environment {
    variables = {
      DRIFT_EVENTS_TABLE       = aws_dynamodb_table.drift_events.name
      REMEDIATION_PROJECT_NAME = aws_codebuild_project.remediation.name
    }
  }
}

resource "aws_sns_topic_subscription" "lambda" {
  topic_arn = aws_sns_topic.drift.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.severity.arn
}

resource "aws_lambda_permission" "sns" {
  statement_id  = "AllowSNSInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.severity.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.drift.arn
}

//Auto remediation Lambda
resource "aws_iam_role" "remediation" {
  name = "terraform-drift-remediation-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "codebuild.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "remediation" {
  name = "terraform-drift-remediation"
  role = aws_iam_role.remediation.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Read/Write the Three-Tier Terraform state from S3
        # Needs PutObject/DeleteObject for state locking during apply
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = [
          "arn:aws:s3:::three-tier-tf-state-us-east-2",
          "arn:aws:s3:::three-tier-tf-state-us-east-2/*",
        ]
      },
      {
        # CloudWatch Logs permissions
        Effect = "Allow"
        Action = [
          "logs:*",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
      },
      # SSM parameters
      {
        Effect = "Allow"
        Action = [
          "ssm:*",
        ]
        Resource = "*"
      },
      {
        # IAM permissions for creating/modifying roles and policies
        # TODO: Scope down to specific resources for production
        Effect = "Allow"
        Action = [
          "iam:*",
        ]
        Resource = "*"
      },
      {
        # EC2 permissions for VPC, instances, security groups, etc.
        Effect = "Allow"
        Action = [
          "ec2:*",
        ]
        Resource = "*"
      },
      {
        # ECR permissions for repositories
        Effect = "Allow"
        Action = [
          "ecr:*",
        ]
        Resource = "*"
      },
      {
        # ECS permissions for clusters, services, task definitions
        Effect = "Allow"
        Action = [
          "ecs:*",
        ]
        Resource = "*"
      },
      {
        # RDS permissions for database instances
        Effect = "Allow"
        Action = [
          "rds:*",
        ]
        Resource = "*"
      },
      {
        # Elastic Load Balancing permissions
        Effect = "Allow"
        Action = [
          "elasticloadbalancing:*",
        ]
        Resource = "*"
      },
      {
        # Auto Scaling permissions
        Effect = "Allow"
        Action = [
          "autoscaling:*",
        ]
        Resource = "*"
      },
      {
        # CloudWatch permissions (metrics, alarms)
        Effect = "Allow"
        Action = [
          "cloudwatch:*",
        ]
        Resource = "*"
      },
      {
        # CloudFront permissions
        Effect = "Allow"
        Action = [
          "cloudfront:*",
        ]
        Resource = "*"
      },
      {
        # Lambda permissions
        Effect = "Allow"
        Action = [
          "lambda:*",
        ]
        Resource = "*"
      },
      {
        # S3 permissions
        Effect = "Allow"
        Action = [
          "s3:*",
        ]
        Resource = "*"
      },
      {
        # Cognito permissions
        Effect = "Allow"
        Action = [
          "cognito-idp:*",
        ]
        Resource = "*"
      },
    ]
  })
}

resource "aws_codebuild_project" "remediation" {
  name          = "terraform-drift-remediation"
  description   = "Runs terraform apply to remediate LOW severity drift"
  build_timeout = 10
  service_role  = aws_iam_role.remediation.arn

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux2-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"
  }

  source {
    type      = "NO_SOURCE"
    buildspec = file("${path.module}/remediation-buildspec.yml")
  }

  logs_config {
    cloudwatch_logs {
      group_name = "/codebuild/terraform-drift-remediation"
    }
  }
}

# ── Phase 4: DynamoDB for Audit Trail ─────────────────────────────────────────
resource "aws_dynamodb_table" "drift_events" {
  name         = "terraform-drift-events"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "project"
  range_key    = "timestamp"

  # Only define attributes used as keys
  # Other attributes (drift_count, high_count, etc.) are stored in items
  # but don't need to be defined in the table schema
  attribute {
    name = "project"
    type = "S"
  }

  attribute {
    name = "timestamp"
    type = "S"
  }

  attribute {
    name = "remediation_build_id"
    type = "S"
  }

  global_secondary_index {
    name            = "remediation-build-id-index"
    hash_key        = "remediation_build_id"
    projection_type = "KEYS_ONLY"
  }

  tags = {
    Name        = "terraform-drift-events"
    Environment = "dev"
  }
}

# ── Phase 4: Remediation Completion Tracking ───────────────────────────────────
resource "aws_iam_role" "remediation_status_lambda" {
  name = "terraform-drift-remediation-status-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "remediation_status_lambda" {
  name = "terraform-drift-remediation-status-lambda"
  role = aws_iam_role.remediation_status_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:Query",
          "dynamodb:UpdateItem",
        ]
        Resource = [
          aws_dynamodb_table.drift_events.arn,
          "${aws_dynamodb_table.drift_events.arn}/index/remediation-build-id-index",
        ]
      },
    ]
  })
}

data "archive_file" "remediation_status_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/remediation_status.py"
  output_path = "${path.module}/lambda/remediation_status.zip"
}

resource "aws_lambda_function" "remediation_status" {
  function_name = "terraform-drift-remediation-status"
  filename      = data.archive_file.remediation_status_lambda.output_path
  handler       = "remediation_status.lambda_handler"
  runtime       = "python3.12"
  role          = aws_iam_role.remediation_status_lambda.arn
  timeout       = 30

  source_code_hash = data.archive_file.remediation_status_lambda.output_base64sha256

  environment {
    variables = {
      DRIFT_EVENTS_TABLE = aws_dynamodb_table.drift_events.name
    }
  }
}

resource "aws_cloudwatch_event_rule" "remediation_status" {
  name        = "terraform-drift-remediation-status"
  description = "Tracks terminal states for Terraform drift remediation builds"

  event_pattern = jsonencode({
    source      = ["aws.codebuild"]
    detail-type = ["CodeBuild Build State Change"]
    detail = {
      project-name = [aws_codebuild_project.remediation.name]
      build-status = [
        "SUCCEEDED",
        "FAILED",
        "FAULT",
        "STOPPED",
        "TIMED_OUT",
      ]
    }
  })
}

resource "aws_cloudwatch_event_target" "remediation_status" {
  rule      = aws_cloudwatch_event_rule.remediation_status.name
  target_id = "RemediationStatusLambda"
  arn       = aws_lambda_function.remediation_status.arn
}

resource "aws_lambda_permission" "eventbridge_remediation_status" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.remediation_status.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.remediation_status.arn
}

resource "aws_iam_role" "drift_api_lambda" {
  name = "terraform-drift-api-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "drift_api_lambda" {
  name = "terraform-drift-api-lambda"
  role = aws_iam_role.drift_api_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:${var.aws_region}:*:*"
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:Query",
        ]
        Resource = aws_dynamodb_table.drift_events.arn
      },
    ]
  })
}

data "archive_file" "drift_api_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/get_drift_events.py"
  output_path = "${path.module}/lambda/get_drift_events.zip"
}

resource "aws_lambda_function" "drift_api" {
  function_name = "terraform-drift-api"
  filename      = data.archive_file.drift_api_lambda.output_path
  handler       = "get_drift_events.lambda_handler"
  runtime       = "python3.12"
  role          = aws_iam_role.drift_api_lambda.arn
  timeout       = 10

  source_code_hash = data.archive_file.drift_api_lambda.output_base64sha256
  environment {
    variables = {
      DRIFT_EVENTS_TABLE = aws_dynamodb_table.drift_events.name
    }
  }
}

#Phase 4 : Drift History HTTP API

resource "aws_apigatewayv2_api" "drift_api" {
  name          = "terraform-drift-history"
  protocol_type = "HTTP"

  cors_configuration {
    allow_headers = ["content-type"]
    allow_methods = ["GET"]
    allow_origins = ["https://${aws_cloudfront_distribution.drift_dashboard.domain_name}"]
    max_age       = 3600
  }
}

resource "aws_apigatewayv2_integration" "drift_api" {
  api_id                 = aws_apigatewayv2_api.drift_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.drift_api.arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "get_drift_events" {
  api_id    = aws_apigatewayv2_api.drift_api.id
  route_key = "GET /drift-history"
  target    = "integrations/${aws_apigatewayv2_integration.drift_api.id}"
  #authorization_type = "AWS_IAM"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.drift_api.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = 20
    throttling_rate_limit  = 10
  }
}

resource "aws_lambda_permission" "drift_api" {
  statement_id  = "AllowApiGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.drift_api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.drift_api.execution_arn}/*/*"
}

# ── Phase 4: Public Read-Only Dashboard ────────────────────────────────────────
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "drift_dashboard" {
  bucket = "terraform-drift-dashboard-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "drift_dashboard" {
  bucket = aws_s3_bucket.drift_dashboard.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_cloudfront_origin_access_control" "drift_dashboard" {
  name                              = "terraform-drift-dashboard"
  description                       = "Private access to the Terraform drift dashboard bucket"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "managed_caching_optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_cloudfront_distribution" "drift_dashboard" {
  enabled             = true
  default_root_object = "index.html"
  price_class         = "PriceClass_100"

  origin {
    domain_name              = aws_s3_bucket.drift_dashboard.bucket_regional_domain_name
    origin_id                = "drift-dashboard-s3"
    origin_access_control_id = aws_cloudfront_origin_access_control.drift_dashboard.id
  }

  default_cache_behavior {
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    target_origin_id       = "drift-dashboard-s3"
    viewer_protocol_policy = "redirect-to-https"
    cache_policy_id        = data.aws_cloudfront_cache_policy.managed_caching_optimized.id
    compress               = true
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

data "aws_iam_policy_document" "drift_dashboard" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.drift_dashboard.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.drift_dashboard.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "drift_dashboard" {
  bucket = aws_s3_bucket.drift_dashboard.id
  policy = data.aws_iam_policy_document.drift_dashboard.json
}

resource "aws_s3_object" "dashboard_index" {
  bucket       = aws_s3_bucket.drift_dashboard.id
  key          = "index.html"
  source       = "${path.module}/dashboard/index.html"
  content_type = "text/html; charset=utf-8"
  etag         = filemd5("${path.module}/dashboard/index.html")
}

resource "aws_s3_object" "dashboard_styles" {
  bucket       = aws_s3_bucket.drift_dashboard.id
  key          = "styles.css"
  source       = "${path.module}/dashboard/styles.css"
  content_type = "text/css; charset=utf-8"
  etag         = filemd5("${path.module}/dashboard/styles.css")
}

resource "aws_s3_object" "dashboard_app" {
  bucket       = aws_s3_bucket.drift_dashboard.id
  key          = "app.js"
  source       = "${path.module}/dashboard/app.js"
  content_type = "application/javascript; charset=utf-8"
  etag         = filemd5("${path.module}/dashboard/app.js")
}

# Scheduled Drift Detection
resource "aws_iam_role" "eventbridge_codebuild" {
  name = "terraform-drift-eventbridge-codebuild"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "events.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "eventbridge_codebuild" {
  name = "terraform-drift-eventbridge-codebuild"
  role = aws_iam_role.eventbridge_codebuild.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "codebuild:StartBuild",
      ]
      Resource = aws_codebuild_project.drift.arn
    }]
  })
}

resource "aws_cloudwatch_event_rule" "drift_schedule" {
  name                = "terraform-drift-schedule"
  description         = "Scheduled rule to trigger Terraform drift detection"
  schedule_expression = "rate(15 minutes)"
  state               = "ENABLED"
}

resource "aws_cloudwatch_event_target" "drift_schedule" {
  rule      = aws_cloudwatch_event_rule.drift_schedule.name
  target_id = "TerraformDriftCodeBuild"
  arn       = aws_codebuild_project.drift.arn
  role_arn  = aws_iam_role.eventbridge_codebuild.arn
}
