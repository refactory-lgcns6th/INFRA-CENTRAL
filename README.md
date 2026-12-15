# INFRA-CENTRAL

벤핏 **중앙 서버** 인프라(Terraform). 벤핏이 직접 운영하는 계정(지금은 팀원 개인 AWS 계정, 서울 리전)에만 배포한다.
고객사에 설치하는 사내 벤핏 인프라는 [INFRA-CUSTOMER](https://github.com/refactory-lgcns6th/INFRA-CUSTOMER) 레포에 있다.

## 만드는 것

| 파일 | 자원 | 비고 |
|---|---|---|
| `network.tf` | VPC, 퍼블릭 서브넷(수집 배치), 프라이빗 서브넷(DB), 보안 그룹 | NAT 없음 |
| `rds.tf` | PostgreSQL 16, db.t4g.micro, 단일 AZ | `enable_central_db`(기본 true)로 끌 수 있음. 비밀번호는 RDS가 Secrets Manager에 자동 생성 |
| `s3.tf` | `raw`(크롤링·공공데이터 원문), `bundle`(Parquet 배포 묶음, `signals/` 신호) | 퍼블릭 차단, 암호화, 직전본 30일, 신호 90일 |
| `ecr.tf` | 수집 배치 이미지 저장소 | 최근 10개만 보관 |
| `batch.tf` | ECS Fargate 작업 + EventBridge Scheduler(매일 03:00 KST) | 같은 작업으로 `migrate`도 실행 |
| `api.tf` | 배포 API(Lambda 함수 URL) | 고객사 키 확인 → S3 서명 URL, 신호 받기. VPC 밖 |
| `secrets.tf` | 공공 API 키, 고객사 키 자리 | 값은 코드에 넣지 않음 |
| `kms.tf` | 배포 묶음 서명 키 (KMS 비대칭, ECC_NIST_P256) | 배치는 서명만, 배포 API는 공개키 읽기만 |
| `budget.tf` | 월 예산 경보(기본 $30) | |
| `bootstrap/` | state 버킷, GitHub OIDC, plan·apply 역할 | 계정마다 맨 처음 한 번 |

테이블(14개)은 여기서 만들지 않는다. 중앙 앱 레포의 `migrations/`가 만든다.

## 앱 레포와 나누는 일

- **INFRA-CENTRAL (여기):** 상자를 만든다. ECR, Fargate 작업 정의, Lambda 함수, 스케줄.
- **중앙 앱 레포:** 내용물을 넣는다. 이미지를 빌드해 ECR에 올리고 `collector_image_tag`를 갱신하거나 새 작업 정의를 등록한다. Lambda 코드를 갱신한다.
- `lambda/distribution_api/`는 처음 만들 때 넣는 자리 채움 코드다. 실제 코드는 앱 CI가 올린다(`ignore_changes`).

## 배포 API 경로

모든 요청에 헤더 `x-customer-id`, `x-customer-key`가 필요하다.

| 경로 | 하는 일 |
|---|---|
| `GET /manifest` | 변경분 받기. 5분짜리 S3 서명 URL을 돌려준다 |
| `POST /signals` | 관리자가 승인한 신호 올리기. 본문 `{"signals": [{"business_no": "1234567890", "item": "볼트 M8"}]}` |

- `POST /signals`는 `business_no`(사업자번호 10자리), `item`(품목) 외의 필드가 있으면 400으로 거부한다. 단가·수량·날짜·고객사명은 받지 않는다.
- 받은 신호는 `bundle` 버킷 `signals/<고객사ID>/<날짜>/` 아래에 쓰고 90일 뒤 지운다. Lambda는 이 접두사에만 쓸 수 있다.
- `lambda/distribution_api/`는 자리 채움 코드다. 실제 코드는 CENTRAL 앱 CI가 올린다.

## 배포 묶음 서명

- 서명 키는 KMS 비대칭 키(`ECC_NIST_P256`, 알고리즘 `ECDSA_SHA_256`)다. 비밀 키는 KMS 밖으로 나오지 않는다.
- 수집 배치 작업 역할은 `kms:Sign`만 할 수 있다. 배포 API Lambda는 `kms:GetPublicKey`만 할 수 있다. 계정 관리자는 키를 관리만 하고 서명은 못 한다.
- 배치 컨테이너는 환경 변수 `SIGNING_KEY_ID`(키 ARN)로 키를 찾는다.
- 공개키 받기 (고객사 동기화 작업에 넣어 둔다):
  ```
  aws kms get-public-key --key-id alias/venfit-central-bundle-signing \
    --query PublicKey --output text | base64 -d > bundle-signing.der
  openssl ec -pubin -inform DER -in bundle-signing.der -out bundle-signing.pem
  ```

### manifest 형식 (데이터 담당 민경완 님과 맞출 것)

`manifest.json`은 묶음 하나를 설명한다. 필드는 아래로 정했고, 세부 이름과 형식은 데이터 담당과 확정한다.

| 필드 | 뜻 |
|---|---|
| `version` | 묶음 버전 (늘어나는 번호) |
| `created_at` | 생성 시각 (ISO 8601, UTC) |
| `files` | 파일 목록. 각 항목은 S3 키와 `sha256` |
| `deleted_count` | 이번 변경분에서 지운 건수 |
| `key_id` | 서명한 KMS 키 ARN |
| `signature` | 위 필드를 정해진 순서로 직렬화한 값에 대한 ECDSA_SHA_256 서명 (base64) |

## 처음 시작하는 순서 (계정 만든 뒤)

1. 루트 계정에 MFA를 걸고, 루트 액세스 키는 만들지 않는다.
2. 콘솔에서 Terraform용 IAM 사용자를 만들고 노트북에 프로필 `venfit-central`로 등록한다.
3. bootstrap (로컬 state):
   ```
   cd bootstrap
   terraform init
   terraform apply -var aws_profile=venfit-central
   ```
   출력값 `state_bucket`, `plan_role_arn`, `apply_role_arn`을 적어 둔다.
4. GitHub 레포 설정 → Variables
   - 레포 변수: `AWS_REGION=ap-northeast-2`, `TF_STATE_BUCKET=<state_bucket>`, `AWS_PLAN_ROLE_ARN=<plan_role_arn>`, `BUDGET_EMAILS=["메일"]`
   - Environment `central` 변수: `AWS_APPLY_ROLE_ARN=<apply_role_arn>`
5. 본체:
   ```
   cp backend.hcl.example backend.hcl        # 버킷 이름 채움
   cp terraform.tfvars.example terraform.tfvars
   terraform init -backend-config=backend.hcl
   terraform plan
   ```
6. 이후는 PR로만 바꾼다. PR에서 plan 결과가 댓글로 달린다.
7. 적용은 main 병합 후 Actions → terraform → **Run workflow**(main)를 직접 눌렀을 때만 된다. 병합만으로는 AWS가 바뀌지 않는다.

## GitHub 설정 (현재)

- Environment `central`: main 브랜치에서만 배포 가능. apply 역할은 이 Environment에서만 쓸 수 있다(OIDC 조건).
- 비공개 레포라 지금 org 요금제(무료)에서는 **브랜치 보호와 Environment 승인자 지정이 적용되지 않는다.** 그래서 apply를 수동 실행으로 제한했다. Team 요금제가 되면 main 보호(PR·CI 필수)와 승인자 지정을 켠다.

## 계정 연결 전에도 되는 것

PR마다 `terraform fmt`, `validate`, `tflint`가 돈다(AWS 접속 없음). plan·apply 작업은 위 변수가 비어 있으면 건너뛴다.

```
terraform init -backend=false
terraform validate
```

## 지킬 것

- 루트 계정 키로 배포하지 않는다. CI는 OIDC 역할만 쓴다.
- `*.tfvars`, `backend.hcl`, `*.tfstate`는 커밋하지 않는다(.gitignore).
- 비밀 값은 Secrets Manager에만 넣는다.
  ```
  aws secretsmanager put-secret-value --secret-id venfit-central/public-api-keys --secret-string '{"data_go_kr":"..."}'
  ```
- 시연이 끝나면 `db_deletion_protection = false`로 바꾸고 `terraform destroy`. state 버킷은 bootstrap에서 따로 지운다.

## 예상 비용 (서울, 50일)

약 $45~55. RDS t4g.micro 약 $30, 저장소 약 $5, 공인 IP 약 $6, Fargate·S3·Lambda 약 $10 이하.
NAT와 인터페이스 엔드포인트를 두지 않아 고정비를 줄였다.
