output "glue_scripts_bucket_name" {
  value = aws_s3_bucket.glue_scripts.bucket
}

output "etl_data_bucket_name" {
  value = aws_s3_bucket.etl_data.bucket
}

output "glue_job_name" {
  value = aws_glue_job.spark_etl.name
}

output "glue_test_script_s3_path" {
  value = "s3://${aws_s3_bucket.glue_scripts.bucket}/${local.glue_script_key}"
}

output "etl_input_prefix" {
  value = local.input_prefix
}

output "etl_output_prefix" {
  value = local.output_prefix
}
