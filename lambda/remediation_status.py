import json
import os

import boto3


dynamodb = boto3.resource("dynamodb")
drift_table = dynamodb.Table(os.environ["DRIFT_EVENTS_TABLE"])

TERMINAL_STATUS = {
    "SUCCEEDED": "REMEDIATION_SUCCEEDED",
    "FAILED": "REMEDIATION_FAILED",
    "FAULT": "REMEDIATION_FAILED",
    "STOPPED": "REMEDIATION_STOPPED",
    "TIMED_OUT": "REMEDIATION_TIMED_OUT",
}


def lambda_handler(event, context):
    """Update a drift event when its remediation CodeBuild build finishes."""
    print(f"Received event: {json.dumps(event)}")

    detail = event.get("detail", {})
    build_id = detail.get("build-id")
    build_status = detail.get("build-status")

    if not build_id or build_status not in TERMINAL_STATUS:
        print("Ignoring event without a terminal remediation build status")
        return {"statusCode": 200, "body": "Event ignored"}

    result = drift_table.query(
        IndexName="remediation-build-id-index",
        KeyConditionExpression="remediation_build_id = :build_id",
        ExpressionAttributeValues={":build_id": build_id},
        ProjectionExpression="#project, #timestamp",
        ExpressionAttributeNames={
            "#project": "project",
            "#timestamp": "timestamp",
        },
    )

    items = result.get("Items", [])
    if not items:
        # Raising allows Lambda's asynchronous retry behavior to handle the
        # unlikely case where CodeBuild finishes before the audit item is saved.
        raise RuntimeError(f"No drift event found for remediation build {build_id}")

    status = TERMINAL_STATUS[build_status]
    for item in items:
        drift_table.update_item(
            Key={
                "project": item["project"],
                "timestamp": item["timestamp"],
            },
            UpdateExpression=(
                "SET #status = :status, "
                "remediation_build_status = :build_status"
            ),
            ExpressionAttributeNames={"#status": "status"},
            ExpressionAttributeValues={
                ":status": status,
                ":build_status": build_status,
            },
        )
        print(
            f"Updated {item['project']}/{item['timestamp']} to {status}"
        )

    return {"statusCode": 200, "body": f"Updated {len(items)} drift event(s)"}
