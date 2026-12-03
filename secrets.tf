# 비밀 값은 자리만 만든다. 값은 콘솔이나 CLI로 넣는다(코드·state에 남기지 않음).
#   aws secretsmanager put-secret-value --secret-id venfit-central/public-api-keys --secret-string '{"data_go_kr":"..."}'
resource "aws_secretsmanager_secret" "public_api_keys" {
  name        = "${local.name}/public-api-keys"
  description = "공공데이터포털·국세청 등 수집용 API 키"
}

resource "aws_secretsmanager_secret" "customer_keys" {
  name        = "${local.name}/customer-keys"
  description = "배포 API를 부르는 고객사별 키 (고객사ID -> 키 해시)"
}

resource "aws_secretsmanager_secret" "bundle_signing_key" {
  name        = "${local.name}/bundle-signing-key"
  description = "배포 묶음 서명용 비밀 키"
}
