output "sqs_queue_url" {
  description = "URL of the drift audit SQS queue"
  value       = aws_sqs_queue.drift_audit.url
}

output "drift_api_url" {
  description = "Base URL for the Terraform drift history API"
  value       = aws_apigatewayv2_api.drift_api.api_endpoint
}

output "drift_dashboard_url" {
  description = "Public URL for the Terraform drift dashboard"
  value       = "https://${aws_cloudfront_distribution.drift_dashboard.domain_name}"
}
