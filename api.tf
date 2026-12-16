# 배포 API: 고객사 동기화 작업(mirror)이 부른다.
#   GET  /manifest : 고객사 키 확인 -> 짧게 유효한 S3 서명 URL. 묶음 파일 자체는 S3에서 받는다.
#   POST /signals  : 관리자가 승인한 신호(사업자번호, 표준 품목 개념, 규격, 근거 유형, 기준 월)만 받아
#                    bundle 버킷 signals/<고객사ID>/ 에 쓴다(내용 해시로 멱등). 쓰기 권한은 이 접두사뿐이다.
# VPC 밖에 둔다(S3 서명만 하면 되므로 NAT 필요 없음).
# 실제 코드는 CENTRAL 앱 레포의 api/에 두고, 그 CI가 함수 코드를 갱신한다.
# 여기 lambda/ 폴더의 코드는 처음 만들 때 넣는 자리 채움용이다.
data "archive_file" "distribution_api" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/distribution_api"
  output_path = "${path.module}/.build/distribution_api.zip"
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "distribution_api" {
  name               = "${local.name}-distribution-api"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "distribution_api_logs" {
  role       = aws_iam_role.distribution_api.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

data "aws_iam_policy_document" "distribution_api" {
  statement {
    sid       = "PresignBundles"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.this["bundle"].arn}/*"]
  }
  statement {
    sid       = "ListBundles"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.this["bundle"].arn]
  }
  statement {
    sid       = "WriteSignalsOnly"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.this["bundle"].arn}/signals/*"]
  }
  statement {
    sid       = "ReadCustomerKeys"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.customer_keys.arn]
  }
}

resource "aws_iam_role_policy" "distribution_api" {
  name   = "distribution-api"
  role   = aws_iam_role.distribution_api.id
  policy = data.aws_iam_policy_document.distribution_api.json
}

resource "aws_cloudwatch_log_group" "distribution_api" {
  name              = "/aws/lambda/${local.name}-distribution-api"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "distribution_api" {
  function_name = "${local.name}-distribution-api"
  role          = aws_iam_role.distribution_api.arn
  runtime       = "python3.12"
  handler       = "handler.handler"
  architectures = ["arm64"]
  timeout       = 10
  memory_size   = 256

  filename         = data.archive_file.distribution_api.output_path
  source_code_hash = data.archive_file.distribution_api.output_base64sha256

  environment {
    variables = {
      BUNDLE_BUCKET        = aws_s3_bucket.this["bundle"].bucket
      CUSTOMER_KEYS_SECRET = aws_secretsmanager_secret.customer_keys.arn
      URL_TTL_SECONDS      = "300"
      SIGNING_KEY_ID       = aws_kms_key.bundle_signing.arn
      SIGNALS_PREFIX       = "signals/"
    }
  }

  depends_on = [aws_cloudwatch_log_group.distribution_api]

  lifecycle {
    # 실제 코드는 앱 CI가 올리므로 Terraform이 되돌리지 않게 한다
    ignore_changes = [filename, source_code_hash]
  }
}

# 인증은 함수 안에서 고객사 키로 한다(함수 URL 자체는 AWS 서명 없이 HTTPS로 받음)
resource "aws_lambda_function_url" "distribution_api" {
  function_name      = aws_lambda_function.distribution_api.function_name
  authorization_type = "NONE"
}
