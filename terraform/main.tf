data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  use_saml       = var.saml_metadata_file != null
  page_url       = "${aws_apigatewayv2_api.page.api_endpoint}/"
  cognito_domain = "https://${aws_cognito_user_pool_domain.page.domain}.auth.${var.region}.amazoncognito.com"
}

# ---------- Sign-in (Cognito) ----------

resource "aws_cognito_user_pool" "page" {
  name = var.name

  admin_create_user_config {
    allow_admin_create_user_only = true # no public sign-up
  }
}

resource "random_id" "domain" {
  byte_length = 4
}

resource "aws_cognito_user_pool_domain" "page" {
  domain       = "${var.name}-${random_id.domain.hex}" # must be unique across all of AWS
  user_pool_id = aws_cognito_user_pool.page.id
}

resource "aws_cognito_identity_provider" "saml" {
  count = local.use_saml ? 1 : 0

  user_pool_id  = aws_cognito_user_pool.page.id
  provider_name = var.saml_provider_name
  provider_type = "SAML"

  provider_details = {
    MetadataFile = file(pathexpand(var.saml_metadata_file))
    IDPInit      = tostring(var.allow_idp_initiated)
  }

  attribute_mapping = {
    email = "email"
  }

  lifecycle {
    # Cognito fills these in from the metadata
    ignore_changes = [
      provider_details["ActiveEncryptionCertificate"],
      provider_details["SLORedirectBindingURI"],
      provider_details["SSORedirectBindingURI"],
    ]
  }
}

resource "aws_cognito_user_pool_client" "page" {
  name         = var.name
  user_pool_id = aws_cognito_user_pool.page.id

  # Public browser client: authorization code flow, no client secret
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  callback_urls                        = [local.page_url]
  supported_identity_providers         = local.use_saml ? [aws_cognito_identity_provider.saml[0].provider_name] : ["COGNITO"]

  # Direct API sign-in stays off. It would issue tokens that let users change their
  # own email attribute, which is what the allow-list checks.
  explicit_auth_flows = ["ALLOW_REFRESH_TOKEN_AUTH"]

  id_token_validity      = 30
  access_token_validity  = 30
  refresh_token_validity = 1

  token_validity_units {
    id_token      = "minutes"
    access_token  = "minutes"
    refresh_token = "days"
  }
}

# ---------- Lambda ----------

data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = "${path.module}/../src"
  output_path = "${path.module}/.build/lambda.zip"
  excludes    = ["__pycache__"]
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "lambda" {
  name = "${var.name}-lambda"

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
  name = "start-stop-tagged-instances"
  role = aws_iam_role.lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ec2:StartInstances", "ec2:StopInstances"]
        Resource = "arn:${data.aws_partition.current.partition}:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/*"
        Condition = {
          StringEquals = { "aws:ResourceTag/${var.tag_key}" = "true" }
        }
      },
      {
        Effect   = "Allow"
        Action   = "ec2:DescribeInstances" # does not support resource-level limits
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.lambda.arn}:*"
      },
    ]
  })
}

resource "aws_lambda_function" "page" {
  function_name    = var.name
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "index.handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  memory_size      = 128
  timeout          = 15

  environment {
    variables = {
      ALLOWED_EMAILS = join(",", var.allowed_emails)
      TAG_KEY        = var.tag_key
      PAGE_TITLE     = var.page_title
      COGNITO_DOMAIN = local.cognito_domain
      CLIENT_ID      = aws_cognito_user_pool_client.page.id
      IDP_NAME       = local.use_saml ? var.saml_provider_name : ""
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda]
}

# ---------- API Gateway ----------

resource "aws_apigatewayv2_api" "page" {
  name          = var.name
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.page.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_rate_limit  = 20
    throttling_burst_limit = 40
  }
}

resource "aws_apigatewayv2_integration" "lambda" {
  api_id                 = aws_apigatewayv2_api.page.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.page.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  api_id           = aws_apigatewayv2_api.page.id
  name             = "cognito"
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]

  jwt_configuration {
    issuer   = "https://${aws_cognito_user_pool.page.endpoint}"
    audience = [aws_cognito_user_pool_client.page.id]
  }
}

# The page itself is public and contains no instance data
resource "aws_apigatewayv2_route" "page" {
  api_id    = aws_apigatewayv2_api.page.id
  route_key = "GET /"
  target    = "integrations/${aws_apigatewayv2_integration.lambda.id}"
}

resource "aws_apigatewayv2_route" "api" {
  api_id             = aws_apigatewayv2_api.page.id
  route_key          = "POST /api"
  target             = "integrations/${aws_apigatewayv2_integration.lambda.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_lambda_permission" "api" {
  statement_id  = "AllowApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.page.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.page.execution_arn}/*/*"
}

# ---------- Optional instance tags ----------

resource "aws_ec2_tag" "controlled" {
  for_each = var.instance_ids

  resource_id = each.value
  key         = var.tag_key
  value       = "true"
}
