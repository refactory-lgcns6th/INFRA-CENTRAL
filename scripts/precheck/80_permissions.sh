#!/usr/bin/env bash
# 80. 점검 시작 시각부터 지금까지의 CloudTrail 기록으로 IAM Access Analyzer 정책 생성을 요청하고,
#     결과를 권한 목록 초안으로 저장한다. **destroy 전에** 돌린다.
#
# 중앙에는 자체 트레일이 없다. 12/22는 같은 계정에 INFRA-CUSTOMER가 만든 트레일(모든 리전, 관리 이벤트)이 있으므로
# 그 ARN을 입력으로 받는다(두 레포는 서로 참조하지 않는다). INFRA-CUSTOMER를 지우기 전에 돌린다.
#
# 필요한 값(환경 변수)
#   TRAIL_ARN             트레일 ARN (INFRA-CUSTOMER: terraform output cloudtrail_arn)
#   ACCESS_ANALYZER_ROLE  Access Analyzer가 트레일을 읽을 서비스 역할 ARN
#   START_TIME            (선택) ISO 8601. 비우면 precheck-results/<환경>/apply-times.md의 첫 시각
#   PRINCIPAL_ARN         (선택) 권한을 뽑을 주체. 기본: 지금 자격 증명
#
# 결과: precheck-results/<환경>/generated-policy.json, required-permissions.draft.md(계정 ID 가림)
# 사용: AWS_PROFILE=<프로필> TRAIL_ARN=arn:... ACCESS_ANALYZER_ROLE=arn:... scripts/precheck/80_permissions.sh [--env ...] [--dry-run] [--yes]
# shellcheck source=scripts/precheck/lib.sh
source "$(dirname "$0")/lib.sh"
parse_args "$@"
confirm_account

TRAIL="${TRAIL_ARN:-}"
ROLE="${ACCESS_ANALYZER_ROLE:-}"
if [ "$DRY_RUN" -eq 0 ]; then
  [ -n "$TRAIL" ] || { echo "TRAIL_ARN을 지정한다(INFRA-CUSTOMER terraform output cloudtrail_arn)." >&2; exit 1; }
  [ -n "$ROLE" ] || { echo "ACCESS_ANALYZER_ROLE을 지정한다(docs/precheck.md \"권한 목록 뽑기\")." >&2; exit 1; }
else
  TRAIL="${TRAIL:-DRY_RUN_TRAIL}"
fi
if [ -z "${PRINCIPAL_ARN:-}" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then PRINCIPAL_ARN="DRY_RUN_PRINCIPAL"
  else
    me=$(aws sts get-caller-identity --query Arn --output text)
    case "$me" in
      *:assumed-role/*) PRINCIPAL_ARN="arn:aws:iam::${ACCOUNT_ID}:role/$(cut -d/ -f2 <<< "$me")" ;;
      *) PRINCIPAL_ARN="$me" ;;
    esac
  fi
fi
if [ -z "${START_TIME:-}" ]; then
  if [ "$DRY_RUN" -eq 1 ]; then START_TIME="2026-12-22T04:00:00Z"
  else
    first=$(grep -m1 -oE '[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}' "${RESULTS_DIR}/apply-times.md" 2>/dev/null)
    [ -n "$first" ] || { echo "START_TIME을 지정한다(예: 2026-12-22T04:00:00Z)." >&2; exit 1; }
    START_TIME=$(date -u -d "$first" '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date -u -j -f '%Y-%m-%d %H:%M:%S' "$first" '+%Y-%m-%dT%H:%M:%SZ')
  fi
fi
log "주체 ${PRINCIPAL_ARN}, 시작 ${START_TIME}, 트레일 ${TRAIL}"

details=$(printf '{"principalArn":"%s"}' "$PRINCIPAL_ARN")
trail=$(printf '{"trails":[{"cloudTrailArn":"%s","allRegions":true}],"accessRole":"%s","startTime":"%s"}' "$TRAIL" "$ROLE" "$START_TIME")
job=$(query aws accessanalyzer start-policy-generation --policy-generation-details "$details" --cloud-trail-details "$trail" --query jobId --output text)
log "작업 ID ${job}"

if [ "$DRY_RUN" -eq 1 ]; then
  run aws accessanalyzer get-generated-policy --job-id "$job"
  exit 0
fi

out="${RESULTS_DIR}/generated-policy.json"
for _ in $(seq 1 60); do
  st=$(aws accessanalyzer get-generated-policy --job-id "$job" --query 'jobDetails.status' --output text)
  case "$st" in SUCCEEDED|FAILED|CANCELED) break ;; esac
  sleep 20
done
[ "$st" = "SUCCEEDED" ] || { echo "정책 생성 ${st}: aws accessanalyzer get-generated-policy --job-id ${job}" >&2; exit 1; }
aws accessanalyzer get-generated-policy --job-id "$job" --include-resource-placeholders > "$out"
log "생성 정책: ${out}"

draft="${RESULTS_DIR}/required-permissions.draft.md"
"$PY" - "$out" > "$draft" <<'PYEOF'
import json, sys, collections
data = json.load(open(sys.argv[1]))
acts = collections.defaultdict(set)
for p in data.get("generatedPolicyResult", {}).get("generatedPolicies", []):
    doc = json.loads(p["policy"])
    for st in doc.get("Statement", []):
        a = st.get("Action", [])
        for x in ([a] if isinstance(a, str) else a):
            svc, _, name = x.partition(":")
            acts[svc].add(name)
print("# 권한 목록 초안 (80_permissions.sh 생성, 계정 ID는 <ACCOUNT_ID>로 가림)\n")
print("| 서비스 | 동작 |\n|---|---|")
for svc in sorted(acts):
    print(f"| {svc} | {', '.join(sorted(acts[svc]))} |")
print("\n손으로 더할 것: iam:PassRole, S3 객체 단위 동작(데이터 이벤트).")
PYEOF
sed -i.bak "s/${ACCOUNT_ID}/<ACCOUNT_ID>/g" "$draft" && rm -f "${draft}.bak"
log "초안: ${draft} -> 읽고 docs/required-permissions.md에 옮긴다"
