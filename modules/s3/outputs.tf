output "bucket_id" {
  description = "Name of the bucket."
  value       = aws_s3_bucket.this.id
}

output "bucket_arn" {
  description = "ARN of the bucket. Use this, plus \"/*\", when scoping an IAM policy to its objects."
  value       = aws_s3_bucket.this.arn
}

output "bucket_domain_name" {
  description = "Global domain name of the bucket."
  value       = aws_s3_bucket.this.bucket_domain_name
}

output "bucket_regional_domain_name" {
  description = "Region-specific domain name. This is the one to use as a CloudFront origin; the global name can cause redirect loops in a new bucket."
  value       = aws_s3_bucket.this.bucket_regional_domain_name
}

output "bucket_policy_json" {
  description = "The rendered bucket policy, for assertion in tests."
  value       = data.aws_iam_policy_document.this.json
}
