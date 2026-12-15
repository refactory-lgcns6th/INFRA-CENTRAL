# INFRA-CENTRAL

벤핏 **중앙 서버** 인프라(Terraform). 배포 대상은 벤핏 운영 계정(팀원 개인 AWS 계정, ap-northeast-2) 하나뿐이다.
상위 폴더의 `../CLAUDE.md`(레포 지도, 팀 Git 규칙)를 먼저 따른다.

## 파일 지도

| 파일 | 자원 |
|---|---|
| `versions.tf` | provider, 기본 태그, `local.name` = `venfit-central` |
| `network.tf` | VPC, 퍼블릭 서브넷(수집 배치), DB 서브넷, 보안 그룹. NAT 없음 |
| `rds.tf` | PostgreSQL 16 t4g.micro 단일 AZ. 비밀번호는 `manage_master_user_password` |
| `s3.tf` | `raw`(원문), `bundle`(배포 묶음) |
| `ecr.tf` | 수집 배치 이미지 |
| `batch.tf` | ECS Fargate 작업 정의 + EventBridge Scheduler(매일 03:00 KST) |
| `api.tf` + `lambda/` | 배포 API (Lambda 함수 URL, VPC 밖). 코드는 자리 채움, 실제는 앱 CI가 올림 |
| `secrets.tf` | 비밀 값 자리만 |
| `budget.tf` | 월 예산 경보 |
| `bootstrap/` | state 버킷, GitHub OIDC, plan·apply 역할 (로컬 state, 계정당 한 번) |

## 해도 되는 명령

```
terraform fmt -recursive
terraform init -backend=false
terraform validate
tflint --init --config .tflint.hcl && tflint --config .tflint.hcl
```
자격 증명이 있을 때만: `terraform init -backend-config=backend.hcl`, `terraform plan`.

## 하지 않는 것

- `terraform apply`, `destroy`, `import`, `state rm/mv/push`, `taint`, `force-unlock` 실행 금지. 적용은 사람이 GitHub Actions의 Run workflow로 한다.
- `aws` CLI로 자원 만들기·바꾸기·지우기 금지(조회만).
- INFRA-CUSTOMER 코드나 state 참조 금지.
- 비밀 값을 변수 기본값·코드·출력에 넣지 않는다. Secrets Manager 자리만 만든다.

## 작성 원칙

- 모든 이름은 `"${local.name}-..."`. 버킷 이름에는 계정 ID를 붙인다.
- 비용이 기준이다: NAT 게이트웨이, 인터페이스 VPC 엔드포인트, Multi-AZ는 넣지 않는다. 새 자원을 추가하면 PR 본문에 월 예상 비용을 적는다(예산 월 $30).
- 앱 코드가 바꾸는 값(이미지 태그, Lambda 코드)은 변수나 `ignore_changes`로 두어 Terraform이 되돌리지 않게 한다.
- 수정 뒤에는 반드시 `terraform fmt -recursive`와 `terraform validate`를 돌린다(CI가 같은 검사를 한다).

## CI (`.github/workflows/terraform.yml`)

- PR·push: `check`(fmt, validate, tflint)를 루트와 `bootstrap/`에서 실행. AWS 접속 없음.
- PR: `plan`은 레포 변수 `AWS_PLAN_ROLE_ARN`이 있을 때만.
- `apply`: main에서 수동 실행(workflow_dispatch) + Environment `central` + 변수 `AWS_APPLY_ROLE_ARN`이 있을 때만.
- 비공개 레포라 현재 요금제에서는 브랜치 보호·승인자 지정이 적용되지 않는다.
