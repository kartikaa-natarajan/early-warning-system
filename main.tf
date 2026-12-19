terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

resource "aws_dynamodb_table" "alerts" {
  name         = "early-warning-alerts"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "alert_id"

  attribute {
    name = "alert_id"
    type = "S"
  }
}

resource "aws_sns_topic" "alerts" {
  name = "early-warning-alerts-topic"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn     = aws_sns_topic.alerts.arn
  protocol      = "email"
  endpoint      = var.alert_email
  filter_policy = jsonencode({ severity = ["critical"] })
}

# Zip the Lambda code
data "archive_file" "receiver_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/receiver.py"
  output_path = "${path.module}/lambda/receiver.zip"
}

# IAM role the Lambda runs as
resource "aws_iam_role" "receiver_role" {
  name = "early-warning-receiver-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

# Only the permissions it needs
resource "aws_iam_role_policy" "receiver_policy" {
  name = "early-warning-receiver-policy"
  role = aws_iam_role.receiver_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem"]
        Resource = aws_dynamodb_table.alerts.arn
      },
      {
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.alerts.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:*:*"
      }
    ]
  })
}

# The Lambda function
resource "aws_lambda_function" "receiver" {
  function_name    = "early-warning-receiver"
  role             = aws_iam_role.receiver_role.arn
  handler          = "receiver.lambda_handler"
  runtime          = "python3.12"
  filename         = data.archive_file.receiver_zip.output_path
  source_code_hash = data.archive_file.receiver_zip.output_base64sha256

  environment {
    variables = {
      TABLE_NAME = aws_dynamodb_table.alerts.name
      TOPIC_ARN  = aws_sns_topic.alerts.arn
    }
  }
}

# API Gateway (HTTP API)
resource "aws_apigatewayv2_api" "api" {
  name          = "early-warning-api"
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_integration" "receiver" {
  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.receiver.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "post_alert" {
  api_id    = aws_apigatewayv2_api.api.id
  route_key = "POST /alert"
  target    = "integrations/${aws_apigatewayv2_integration.receiver.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true
}

# Allow API Gateway to call the Lambda
resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.receiver.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/*"
}