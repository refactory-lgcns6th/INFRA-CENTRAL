"""배포 API 자리 채움 코드 (실제 구현은 CENTRAL 앱 레포 api/).

요청:  GET <함수 URL>/manifest      헤더 x-customer-id, x-customer-key
응답:  {"manifest_url": "<5분짜리 S3 서명 URL>"}
고객사 키는 Secrets Manager에 {고객사ID: sha256(키)} 형태로 둔다.
"""
import hashlib
import hmac
import json
import os

import boto3

s3 = boto3.client("s3")
sm = boto3.client("secretsmanager")
BUCKET = os.environ["BUNDLE_BUCKET"]
TTL = int(os.environ.get("URL_TTL_SECONDS", "300"))
_keys = None


def _customer_keys():
    global _keys
    if _keys is None:
        raw = sm.get_secret_value(SecretId=os.environ["CUSTOMER_KEYS_SECRET"]).get("SecretString") or "{}"
        _keys = json.loads(raw)
    return _keys


def _resp(code, body):
    return {"statusCode": code, "headers": {"content-type": "application/json"}, "body": json.dumps(body)}


def handler(event, _context):
    h = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    cid, key = h.get("x-customer-id", ""), h.get("x-customer-key", "")
    want = _customer_keys().get(cid)
    got = hashlib.sha256(key.encode()).hexdigest()
    if not cid or not want or not hmac.compare_digest(want, got):
        return _resp(401, {"error": "unauthorized"})

    if event.get("rawPath", "/") != "/manifest":
        return _resp(404, {"error": "not found"})

    url = s3.generate_presigned_url("get_object", Params={"Bucket": BUCKET, "Key": "manifest.json"}, ExpiresIn=TTL)
    return _resp(200, {"manifest_url": url, "expires_in": TTL})
