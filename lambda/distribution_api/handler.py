"""배포 API 자리 채움 코드 (실제 구현은 CENTRAL 앱 레포 api/).

모든 요청에 헤더 x-customer-id, x-customer-key 가 필요하다.
고객사 키는 Secrets Manager에 {고객사ID: sha256(키)} 형태로 둔다.

GET  /manifest  변경분 받기. 응답 {"manifest_url": "<5분짜리 S3 서명 URL>", "expires_in": 300}
POST /signals   승인 신호 올리기. 본문 {"signals": [{"business_no": "1234567890", "item": "볼트 M8"}]}
                허용 필드(business_no, item) 밖의 값은 거부한다. 단가·수량·날짜·고객사명은 받지 않는다.
"""
import base64
import datetime
import hashlib
import hmac
import json
import os
import re
import uuid

import boto3

s3 = boto3.client("s3")
sm = boto3.client("secretsmanager")
BUCKET = os.environ["BUNDLE_BUCKET"]
TTL = int(os.environ.get("URL_TTL_SECONDS", "300"))

SIGNAL_FIELDS = {"business_no", "item"}
MAX_SIGNALS = 500
MAX_BODY_BYTES = 256 * 1024
BUSINESS_NO = re.compile(r"^\d{10}$")
MAX_ITEM_LEN = 100

_keys = None


def _customer_keys():
    global _keys
    if _keys is None:
        raw = sm.get_secret_value(SecretId=os.environ["CUSTOMER_KEYS_SECRET"]).get("SecretString") or "{}"
        _keys = json.loads(raw)
    return _keys


def _resp(code, body):
    return {"statusCode": code, "headers": {"content-type": "application/json"}, "body": json.dumps(body, ensure_ascii=False)}


def _authorized_customer(headers):
    cid, key = headers.get("x-customer-id", ""), headers.get("x-customer-key", "")
    want = _customer_keys().get(cid)
    got = hashlib.sha256(key.encode()).hexdigest()
    if not cid or not want or not hmac.compare_digest(want, got):
        return None
    return cid


def _get_manifest():
    url = s3.generate_presigned_url("get_object", Params={"Bucket": BUCKET, "Key": "manifest.json"}, ExpiresIn=TTL)
    return _resp(200, {"manifest_url": url, "expires_in": TTL})


def _validate_signals(payload):
    """허용 필드만 남았는지 확인한다. 문제가 있으면 (None, 이유)를 돌려준다."""
    if not isinstance(payload, dict) or set(payload) != {"signals"}:
        return None, "본문은 signals 하나만 담아야 한다"
    signals = payload["signals"]
    if not isinstance(signals, list) or not 1 <= len(signals) <= MAX_SIGNALS:
        return None, f"signals는 1~{MAX_SIGNALS}개 목록이어야 한다"
    clean = []
    for i, s in enumerate(signals):
        if not isinstance(s, dict) or set(s) != SIGNAL_FIELDS:
            return None, f"signals[{i}]: 허용 필드는 business_no, item 뿐이다"
        bno, item = s["business_no"], s["item"]
        if not isinstance(bno, str) or not BUSINESS_NO.match(bno.replace("-", "")):
            return None, f"signals[{i}].business_no: 사업자번호 10자리여야 한다"
        if not isinstance(item, str) or not 1 <= len(item.strip()) <= MAX_ITEM_LEN:
            return None, f"signals[{i}].item: 1~{MAX_ITEM_LEN}자 문자열이어야 한다"
        clean.append({"business_no": bno.replace("-", ""), "item": item.strip()})
    return clean, None


def _post_signals(event, cid):
    body = event.get("body") or ""
    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode("utf-8")
    if len(body.encode("utf-8")) > MAX_BODY_BYTES:
        return _resp(413, {"error": "too large"})
    try:
        payload = json.loads(body)
    except ValueError:
        return _resp(400, {"error": "invalid json"})

    signals, reason = _validate_signals(payload)
    if signals is None:
        return _resp(400, {"error": "rejected", "reason": reason})

    now = datetime.datetime.now(datetime.timezone.utc)
    key = f"signals/{cid}/{now:%Y-%m-%d}/{uuid.uuid4()}.json"
    record = {"received_at": now.isoformat(), "signals": signals}
    s3.put_object(Bucket=BUCKET, Key=key, Body=json.dumps(record, ensure_ascii=False).encode("utf-8"),
                  ContentType="application/json")
    return _resp(202, {"accepted": len(signals)})


def handler(event, _context):
    h = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    cid = _authorized_customer(h)
    if cid is None:
        return _resp(401, {"error": "unauthorized"})

    method = ((event.get("requestContext") or {}).get("http") or {}).get("method", "GET")
    path = event.get("rawPath", "/")

    if method == "GET" and path == "/manifest":
        return _get_manifest()
    if method == "POST" and path == "/signals":
        return _post_signals(event, cid)
    return _resp(404, {"error": "not found"})
