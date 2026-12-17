# 중앙 사전 점검 (12/22 화, 팀원 개인 계정)

venfit-infra-customer 사전 점검과 **같은 계정**에서 한다. 하루 순서는 아래와 같다(고객사 쪽 자세한 내용은 venfit-infra-customer `docs/precheck.md`).

| 시각 | 어디서 | 명령 | 하는 일 |
|---|---|---|---|
| 09:00 | venfit-infra-customer | `make precheck-preflight` → `bootstrap` → `apply` → `verify` | 고객사 만들기·확인 |
| 13:00 | venfit-infra-central | `make precheck-preflight` | 도구, VPC 한도(고객사 2개 + 중앙 1개), Fargate·Lambda 한도(조회만) |
| 13:10 | venfit-infra-central | `make precheck-bootstrap` | **사전 점검 추적·Access Analyzer 역할 먼저**(`create_precheck_trail=true`), 그다음 state 버킷(`create_github_roles=false`), `backend.precheck.hcl` |
| 13:20 | venfit-infra-central | `make precheck-apply` | apply → 다시 plan(변경 0). 15분 안팎(RDS가 가장 오래 걸린다) |
| 14:00 | venfit-infra-central | `make precheck-verify` | 아래 확인 표. 끝나면 `precheck-results/precheck/link.env`가 생긴다 |
| 15:00 | venfit-infra-customer | `make precheck-link` | 둘을 함께 띄운 채 고객사 파드 → 중앙 배포 API 연결 시험(`link.env`를 입력으로) |
| 16:00 | 두 레포 | `make precheck-permissions` | 실제 쓴 권한 뽑기. 각 레포 bootstrap이 만든 추적·역할을 쓴다(입력 값 없음) |
| 17:00 | 두 레포 | `make precheck-destroy` → `make precheck-leftovers` | 둘 다 지우고 남은 자원 찾기. leftovers가 사전 점검 추적·역할도 지운다 |

명령 앞에 `AWS_PROFILE=<프로필>`을 붙인다. 모든 스크립트는 시작할 때 프로필과 계정 ID를 보여 주고 "이 계정이 맞습니까?"를 묻는다. `DRY_RUN=1`이면 실행할 명령만 출력한다(AWS 접속 없음).

## 사람이 채울 값

| 파일·변수 | 칸 | 값 |
|---|---|---|
| `envs/precheck.tfvars` (`envs/precheck.tfvars.example` 복사) | `aws_profile` | 개인 계정 IAM 사용자 프로필(고객사와 같은 것) |
| | `budget_emails` | 예산 알림 메일 |
| 환경 변수 | `AWS_PROFILE` | 위 프로필 |
| 환경 변수(16:00, 운영 계정만) | `TRAIL_ARN`, `ACCESS_ANALYZER_ROLE` | 사전 점검은 비운다(bootstrap이 만든다). 운영 계정은 그 계정의 추적과 직접 준비한 서비스 역할 ARN |

## 확인 표 (`30_verify.sh`)

| 항목 | 어떻게 | FAIL이면 먼저 볼 곳 |
|---|---|---|
| 배치 1회 실행 | 수집 배치 작업 정의의 역할·네트워크·환경 변수를 그대로 쓰고, 컨테이너만 공개 이미지 두 개로 바꾼 작업(`venfit-central-precheck`)을 한 번 돌린다(수집 이미지는 아직 없다) | `precheck-results/precheck/batch.txt`: 이미지 받기(퍼블릭 서브넷 공인 IP), 실행 역할 비밀 값 권한 |
| 중앙 DB 연결 | 배치 안 `psql`(postgres 16.16-alpine)로 접속, `sslmode=require` | DB 보안 그룹(배치 SG만 허용), RDS 관리 비밀 값 |
| KMS 서명(배치 역할) | 배치 역할로 `kms:Sign` → 봉투 형식 `manifest.json`을 bundle 버킷에 | 키 정책 `CollectorSignOnly`, 배치 역할 S3 쓰기 |
| 배포 API 인증 | 키 없음·틀린 키 → 401 | Lambda 로그 `/aws/lambda/venfit-central-distribution-api` |
| 배포 API GET /manifest | 시험 고객사 키(`customer-keys`에 해시만 더한다, 기존 키는 그대로) → 200 | 비밀 값 `customer-keys` 형식 `{고객사ID: sha256(키)}` |
| 신호 금지 필드 거부 | `unit_price`가 섞인 신호 → 400 | `handler.py` 금지 필드 |
| 신호 받기 | 다섯 필드 신호 1건 → 202, `signals/<고객사ID>/`에 저장 | Lambda 역할 `WriteSignalsOnly` |
| S3 서명 URL | 받은 URL로 200, 유효 300초, 서명을 바꾸면 403 | Lambda 역할 `PresignBundles` |
| 서명 검증(공개 키) | `kms get-public-key` → PEM, 노트북 `openssl`로 검증. payload를 바꾸면 실패해야 통과 | 키 사양 `ECC_NIST_P256`, 봉투의 `payload`·`signature` |
| 수집 스케줄·예산 | 스케줄 상태(사전 점검은 DISABLED), 예산 있음 | |

- 시험 매니페스트 형식은 CENTRAL `contracts/bundle-manifest.md` 초안 v0의 봉투다. 서명은 `MessageType = RAW`로 payload를 넘긴다(KMS가 SHA-256을 계산하므로 다이제스트를 넘긴 것과 같은 서명).
- 시험용 고객사 키·API 주소·공개 키는 `precheck-results/precheck/link.env`, `bundle-signing.pem`에 남는다(커밋하지 않음). 15:00 연결 시험의 입력이다.

## 권한 목록 뽑기 (16:00)

- 중앙 본체에는 추적이 없다. 그래서 `10_bootstrap.sh`가 사전 점검에서만 추적 `venfit-central-precheck-trail`(모든 리전·글로벌 서비스 관리 이벤트, S3 `venfit-central-precheck-trail-<계정 ID>`)과 역할 `service-role/AccessAnalyzerMonitorServiceRole_venfit-central`을 **맨 먼저** 만든다. state 버킷·본체 apply 전 작업까지 기록된다. 고객사 추적을 빌려 쓰지 않는다.
- 역할 권한은 IAM 사용 설명서 예시와 같다: 신뢰 주체 `access-analyzer.amazonaws.com`, `cloudtrail:GetTrail`, `iam:GenerateServiceLastAccessedDetails`, `iam:GetServiceLastAccessedDetails`, 추적 버킷 `s3:GetObject`·`s3:ListBucket`.
- `80_permissions.sh`의 시작 시각은 `apply-times.md` 첫 줄(추적을 만든 시각)이다. `99_leftovers.sh`가 추적·역할을 지우므로 그 전에 뽑는다.
- 두 레포를 **같은 IAM 사용자**로 돌리면 시간이 겹치는 동안 서로의 동작이 두 초안에 섞인다. 초안을 서비스별로 보고 이 레포 것만 옮긴다(고객사: eks, ec2, elasticloadbalancing, bedrock 등 / 중앙: ecs, lambda, kms, scheduler 등). 깔끔하게 나누려면 레포마다 다른 IAM 사용자(프로필)로 돌린다.

## 지우기

- `envs/precheck.tfvars.example`에 지우기 값이 들어 있다: `db_deletion_protection = false`, `db_skip_final_snapshot = true`, `secret_recovery_window_days = 0`, `force_destroy_data = true`.
- 서명 KMS 키는 7일(최소) 삭제 대기로 남는다. 별칭은 바로 지워져 같은 날 다시 만들 수 있다.
- `99_leftovers.sh`는 먼저 bootstrap을 `create_precheck_trail=false`로 다시 apply해 사전 점검 추적·역할을 지운다(추적 버킷은 로그와 함께).
- state 버킷은 `prevent_destroy`라 스크립트가 지우지 않는다. 마지막에 `99_leftovers.sh`가 알려 주는 명령으로 사람이 지운다.

## 미리 할 일

- 노트북: terraform 1.10 이상, AWS CLI v2, python3, openssl, curl, make (Git Bash에는 openssl·curl이 들어 있다).
- 이 레포를 main 최신으로 받는다.
