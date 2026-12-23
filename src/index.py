"""Start/stop page for tagged EC2 instances. Serves the page (GET /) and its API (POST /api)."""
import base64
import html
import json
import os
from pathlib import Path

import boto3
from botocore.exceptions import ClientError

ec2 = boto3.client("ec2")
TAG_KEY = os.environ.get("TAG_KEY", "PowerControl")
ALLOWED = {e.strip().lower() for e in os.environ["ALLOWED_EMAILS"].split(",") if e.strip()}

CONFIG = {
    "domain": os.environ["COGNITO_DOMAIN"],
    "clientId": os.environ["CLIENT_ID"],
    "idp": os.environ.get("IDP_NAME", ""),
}
PAGE = (
    Path(__file__).with_name("page.html").read_text(encoding="utf-8")
    .replace("__TITLE__", html.escape(os.environ.get("PAGE_TITLE", "EC2 VMs")))
    .replace("__CONFIG__", json.dumps(CONFIG).replace("<", "\\u003c"))
)


def resp(code, body, ctype="application/json"):
    return {
        "statusCode": code,
        "headers": {"Content-Type": ctype, "Cache-Control": "no-store",
                    "X-Content-Type-Options": "nosniff",
                    "Content-Security-Policy": "frame-ancestors 'none'"},
        "body": body if isinstance(body, str) else json.dumps(body),
    }


def states():
    """Instances tagged <TAG_KEY>=true. Only id, Name tag and state leave this function."""
    out = []
    pages = ec2.get_paginator("describe_instances").paginate(Filters=[
        {"Name": f"tag:{TAG_KEY}", "Values": ["true"]},
        {"Name": "instance-state-name",
         "Values": ["pending", "running", "stopping", "stopped"]},
    ])
    for page in pages:
        for res in page["Reservations"]:
            for i in res["Instances"]:
                name = next((t["Value"] for t in i.get("Tags", []) if t["Key"] == "Name"), i["InstanceId"])
                out.append({"id": i["InstanceId"], "name": name, "state": i["State"]["Name"]})
    return sorted(out, key=lambda x: x["name"].lower())


def handler(event, context):
    rc = event.get("requestContext", {})
    method = rc.get("http", {}).get("method", "")
    path = event.get("rawPath", "/")

    if method == "GET" and path == "/":
        return resp(200, PAGE, "text/html; charset=utf-8")
    if not (method == "POST" and path == "/api"):
        return resp(404, {"error": "not found"})

    # JWT already validated by API Gateway (Cognito issuer + this app client).
    claims = rc.get("authorizer", {}).get("jwt", {}).get("claims", {})
    email = str(claims.get("email", "")).lower()
    if email not in ALLOWED:
        return resp(403, {"error": "not authorized"})

    body = event.get("body") or "{}"
    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode()
    try:
        req = json.loads(body)
    except Exception:
        return resp(400, {"error": "bad request"})

    action, iid = req.get("action"), req.get("instance")
    if action in ("start", "stop"):
        if iid not in {x["id"] for x in states()}:
            return resp(403, {"error": "not allowed"})
        print(json.dumps({"user": email, "action": action, "instance": iid}))  # audit log
        try:
            if action == "start":
                ec2.start_instances(InstanceIds=[iid])
            else:
                ec2.stop_instances(InstanceIds=[iid])
        except ClientError as e:  # e.g. InsufficientInstanceCapacity
            print(json.dumps({"user": email, "action": action, "instance": iid, "error": str(e)}))
            return resp(502, {"error": f"AWS could not {action} this VM: {e.response['Error']['Code']}"})
    elif action != "status":
        return resp(400, {"error": "unknown action"})

    return resp(200, {"user": email, "instances": states()})
