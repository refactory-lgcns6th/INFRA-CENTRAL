# 중앙 apply에 필요한 권한 (12/22 사전 점검 뒤 채움)

`scripts/precheck/80_permissions.sh`가 CloudTrail 기록으로 만든 초안(`precheck-results/<환경>/required-permissions.draft.md`)을 읽고 옮긴다.
공개 레포라 계정 ID는 적지 않는다(`<ACCOUNT_ID>`).

| 서비스 | 동작 | 비고 |
|---|---|---|
| (12/22 뒤 채움) | | |

손으로 더할 것: `iam:PassRole`(배치 실행·작업 역할, Lambda 역할, 스케줄러 역할), S3 객체 단위 동작(데이터 이벤트는 기록에 없다).
