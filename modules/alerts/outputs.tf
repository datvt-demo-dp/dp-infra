output "topic_arn" {
  description = "SNS topic CloudWatch alarms publish to."
  value       = aws_sns_topic.alarms.arn
}

output "topic_arns" {
  description = "The topic as a list, for an alarm's `alarm_actions`."
  value       = [aws_sns_topic.alarms.arn]
}

output "forwarder_function_name" {
  description = "The function forwarding alarms to Discord."
  value       = aws_lambda_function.forwarder.function_name
}
