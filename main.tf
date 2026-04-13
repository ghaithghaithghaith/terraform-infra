terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.aws_region
  access_key = var.aws_access_key_id
  secret_key = var.aws_secret_access_key
}

resource "random_string" "suffix" {
  length  = 8
  upper   = false
  lower   = true
  numeric = true
  special = false
}

locals {
  glue_scripts_bucket_name = "glue-scripts-${random_string.suffix.result}"
  etl_data_bucket_name     = "etl-data-${random_string.suffix.result}"

  input_prefix  = "input/"
  output_prefix = "output/"

  glue_script_key = "jobs/spark_etl_test.py"
}

resource "aws_s3_bucket" "glue_scripts" {
  bucket        = local.glue_scripts_bucket_name
  force_destroy = true
}

resource "aws_s3_bucket" "etl_data" {
  bucket        = local.etl_data_bucket_name
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "glue_scripts" {
  bucket = aws_s3_bucket.glue_scripts.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_versioning" "etl_data" {
  bucket = aws_s3_bucket.etl_data.id
  versioning_configuration {
    status = "Enabled"
  }
}

# TEST Spark script uploaded to S3 so Glue job creation succeeds.
resource "aws_s3_object" "glue_test_script" {
  bucket = aws_s3_bucket.glue_scripts.id
  key    = local.glue_script_key

  content_type = "text/x-python"

  content = <<-PY
print("Hello from TEST Spark script")
PY

  depends_on = [
    aws_s3_bucket_versioning.glue_scripts
  ]
}

# IAM role for Glue job (Glue-managed execution role pattern).
data "aws_iam_policy_document" "glue_assume_role" {
  statement {
    effect = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["glue.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "glue_job_role" {
  name               = "glue-job-role-${random_string.suffix.result}"
  assume_role_policy = data.aws_iam_policy_document.glue_assume_role.json
}

data "aws_iam_policy_document" "glue_job_policy" {
  statement {
    sid     = "S3ReadWriteDataLake"
    effect  = "Allow"
    actions = [
      "s3:ListBucket"
    ]
    resources = [
      aws_s3_bucket.etl_data.arn
    ]
  }

  statement {
    sid     = "S3ReadWriteDataLakeObjects"
    effect  = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
      "s3:ListBucketMultipartUploads",
      "s3:ListMultipartUploadParts"
    ]
    resources = [
      "${aws_s3_bucket.etl_data.arn}/${local.input_prefix}*",
      "${aws_s3_bucket.etl_data.arn}/${local.output_prefix}*"
    ]
  }

  statement {
    sid     = "S3ReadGlueScripts"
    effect  = "Allow"
    actions = [
      "s3:GetObject"
    ]
    resources = [
      "${aws_s3_bucket.glue_scripts.arn}/${local.glue_script_key}"
    ]
  }

  statement {
    sid     = "CloudWatchLogs"
    effect  = "Allow"
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "glue_job_inline" {
  name   = "glue-job-policy-${random_string.suffix.result}"
  role   = aws_iam_role.glue_job_role.id
  policy = data.aws_iam_policy_document.glue_job_policy.json
}

# Glue job configured to use the TEST script in the scripts bucket.
resource "aws_glue_job" "spark_etl" {
  name        = "spark-glue-job-${random_string.suffix.result}"
  description = "Spark ETL/ELT job reading from S3 input prefix and writing to S3 output prefix (TEST script placeholder)."

  role_arn       = aws_iam_role.glue_job_role.arn
  glue_version   = "5.0"
  worker_type    = "G.1X"
  number_of_workers = 2
  timeout        = 2880
  max_retries    = 0

  command {
    name            = "glueetl"
    python_version = "3"
    script_location = "s3://${aws_s3_bucket.glue_scripts.bucket}/${local.glue_script_key}"
  }

  default_arguments = {
    "--job-language" = "python"

    # Pass data locations to the script (script can read these args).
    "--input_bucket"  = aws_s3_bucket.etl_data.bucket
    "--input_prefix"  = local.input_prefix
    "--output_bucket" = aws_s3_bucket.etl_data.bucket
    "--output_prefix" = local.output_prefix

    # Enable continuous logging (optional but useful).
    "--enable-continuous-cloudwatch-log" = "true"
    "--enable-continuous-log-filter"     = "true"
    "--continuous-log-logGroup"          = "/aws-glue/jobs"
    "--enable-metrics"                   = ""
    "--enable-auto-scaling"              = "true"
  }

  execution_property {
    max_concurrent_runs = 1
  }

  depends_on = [
    aws_s3_object.glue_test_script,
    aws_iam_role_policy.glue_job_inline
  ]
}
