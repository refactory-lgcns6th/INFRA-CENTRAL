#!/usr/bin/env bash
# 99. 남은 자원 찾기(조회만). 남은 게 있으면 목록과 지우는 명령을 출력한다. 지우는 것은 사람이 한다.
# 대상(이름이 venfit-central로 시작하는 것): RDS 인스턴스·스냅샷, S3 버킷(state 버킷 포함), ECR, 비밀 값, 로그 그룹,
#   ECS 클러스터, 사전 점검 작업 정의, Lambda, 스케줄, VPC, IAM 역할, KMS 키(삭제 대기가 아닌 것)
#
# 사용: AWS_PROFILE=<프로필> scripts/precheck/99_leftovers.sh [--env precheck|prod] [--dry-run] [--yes]
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
confirm_account
set +e

P="$NAME_PREFIX"
found=0
show() { # $1 종류, $2 목록, $3 지우는 명령 틀(%s 자리에 ID)
  local kind="$1" list="$2" cmd="$3" id
  if [ "$DRY_RUN" -eq 1 ]; then return; fi
  if [ -z "$list" ] || [ "$list" = "None" ]; then result "$kind" PASS "남은 것 없음"; return; fi
  result "$kind" FAIL "$(tr '\n\t' '  ' <<< "$list")"
  found=1
  for id in $list; do printf '  지우기: %s\n' "${cmd//%s/$id}"; done
}

show "RDS 인스턴스" "$(query aws rds describe-db-instances --query "DBInstances[?starts_with(DBInstanceIdentifier, '${P}')].DBInstanceIdentifier" --output text)" \
  "aws rds delete-db-instance --db-instance-identifier %s --skip-final-snapshot"
show "RDS 스냅샷(수동)" "$(query aws rds describe-db-snapshots --snapshot-type manual --query "DBSnapshots[?starts_with(DBSnapshotIdentifier, '${P}')].DBSnapshotIdentifier" --output text)" \
  "aws rds delete-db-snapshot --db-snapshot-identifier %s"
show "S3 버킷" "$(query aws s3api list-buckets --query "Buckets[?starts_with(Name, '${P}-')].Name" --output text)" \
  "aws s3 rb s3://%s --force   # state 버킷(${P}-tfstate-*)은 마지막에. 버전 보관 버킷은 콘솔 '비우기'가 확실하다"
show "ECR 저장소" "$(query aws ecr describe-repositories --query "repositories[?starts_with(repositoryName, '${P}/')].repositoryName" --output text)" \
  "aws ecr delete-repository --force --repository-name %s"
show "비밀 값" "$(query aws secretsmanager list-secrets --include-planned-deletion --query "SecretList[?starts_with(Name, '${P}/')].Name" --output text)" \
  "aws secretsmanager delete-secret --force-delete-without-recovery --secret-id %s"
show "로그 그룹" "$(query aws logs describe-log-groups --query "logGroups[?contains(logGroupName, '${P}')].logGroupName" --output text)" \
  "aws logs delete-log-group --log-group-name %s"
show "ECS 클러스터" "$(query aws ecs list-clusters --query "clusterArns[?contains(@, '${P}')]" --output text)" \
  "aws ecs delete-cluster --cluster %s"
show "사전 점검 작업 정의" "$(query aws ecs list-task-definitions --family-prefix "${P}-precheck" --status ACTIVE --query 'taskDefinitionArns[]' --output text)" \
  "aws ecs deregister-task-definition --task-definition %s"
show "Lambda" "$(query aws lambda list-functions --query "Functions[?starts_with(FunctionName, '${P}')].FunctionName" --output text)" \
  "aws lambda delete-function --function-name %s"
show "스케줄" "$(query aws scheduler list-schedules --name-prefix "${P}" --query 'Schedules[].Name' --output text)" \
  "aws scheduler delete-schedule --name %s"
show "VPC" "$(query aws ec2 describe-vpcs --filters "Name=tag:Name,Values=${P}" --query 'Vpcs[].VpcId' --output text)" \
  "aws ec2 delete-vpc --vpc-id %s   # 서브넷·보안 그룹·ENI를 먼저 지운다"
show "IAM 역할" "$(query aws iam list-roles --query "Roles[?starts_with(RoleName, '${P}-')].RoleName" --output text)" \
  "aws iam delete-role --role-name %s   # 붙은 정책을 먼저 뗀다"

if [ "$DRY_RUN" -eq 0 ]; then
  keys=""
  for k in $(aws kms list-aliases --query "Aliases[?starts_with(AliasName, 'alias/${P}')].TargetKeyId" --output text); do
    [ "$(aws kms describe-key --key-id "$k" --query KeyMetadata.KeyState --output text)" = "PendingDeletion" ] || keys="${keys} ${k}"
  done
  show "KMS 키(삭제 대기 아님)" "${keys# }" "aws kms schedule-key-deletion --key-id %s --pending-window-in-days 7"
else
  run aws kms list-aliases --query "Aliases[?starts_with(AliasName, 'alias/${P}')]"
  result "남은 자원" SKIP "dry-run"
fi

write_results "leftovers.md"
[ "$DRY_RUN" -eq 1 ] && exit 0
if [ "$found" -eq 1 ]; then
  log "남은 자원이 있다. 위 명령은 사람이 확인하고 실행한다."
  exit 1
fi
log "남은 유료 자원 없음. 서명 KMS 키는 7일 뒤 지워진다(삭제 대기 중에는 요금이 없다는 것은 AWS 요금 페이지에서 확인한다)."
