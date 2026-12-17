#!/bin/sh
# 사전 점검 배치 컨테이너 2: 시험용 manifest를 만들어 KMS로 서명하고 bundle 버킷에 올린다(aws-cli 이미지).
# 형식은 CENTRAL contracts/bundle-manifest.md 초안 v0의 봉투(envelope)다. 파일 목록은 비어 있다.
# 서명: 수집 배치 작업 역할로 kms:Sign(ECDSA_SHA_256). MessageType RAW로 payload를 그대로 넘기면
#       KMS가 SHA-256을 계산해 서명한다(DIGEST로 다이제스트를 넘긴 것과 같은 서명). payload가 작아 원문 크기 제한(4KB) 안이다.
# 마지막 줄에 SIGN_OK 또는 SIGN_FAIL을 찍는다.
set -eu
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '{"created_at":"%s","deleted_count":0,"files":[],"mirror_schema":"precheck","previous_version":null,"type":"snapshot","version":1}' "$now" > /tmp/payload.json
if ! sig=$(aws kms sign --key-id "$SIGNING_KEY_ID" --message fileb:///tmp/payload.json --message-type RAW \
             --signing-algorithm ECDSA_SHA_256 --query Signature --output text); then
  echo SIGN_FAIL
  exit 1
fi
payload=$(base64 -w0 /tmp/payload.json)
printf '{"format":"venfit-bundle-manifest","format_version":0,"payload":"%s","key_id":"%s","signing_algorithm":"ECDSA_SHA_256","signature":"%s"}' \
  "$payload" "$SIGNING_KEY_ID" "$sig" > /tmp/manifest.json
aws s3 cp /tmp/manifest.json "s3://${BUNDLE_BUCKET}/manifest.json" --content-type application/json
echo SIGN_OK
