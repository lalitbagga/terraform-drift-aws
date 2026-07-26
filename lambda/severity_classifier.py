import json
import os
from datetime import datetime, timezone
import boto3

codebuild = boto3.client("codebuild")
dynamodb = boto3.resource("dynamodb")
drift_table = dynamodb.Table(os.environ["DRIFT_EVENTS_TABLE"])

# Severity definitions
HIGH_RISK_TYPES = {
    "aws_security_group",
    "aws_security_group_rule",
    "aws_vpc_security_group_ingress_rule",
    "aws_vpc_security_group_egress_rule",
    "aws_iam_role",
    "aws_iam_policy",
    "aws_iam_role_policy",
    "aws_iam_user",
    "aws_iam_group",
    "aws_iam_access_key",
}

MEDIUM_RISK_TYPES = {
    "aws_instance",
    "aws_db_instance",
    "aws_ecs_cluster",
    "aws_ecs_service",
    "aws_ecs_task_definition",
    "aws_lb",
    "aws_lb_listener",
    "aws_lb_target_group",
    "aws_nat_gateway",
    "aws_route_table",
    "aws_network_acl",
}


def classify_change(resource_type, actions):
    """Classify a single resource change by severity."""
    if resource_type in HIGH_RISK_TYPES:
        # Security/IAM changes are always HIGH
        return "HIGH"
    elif resource_type in MEDIUM_RISK_TYPES:
        # Delete or replace is more concerning than update
        if "delete" in actions or "replace" in actions:
            return "HIGH"
        # Updates on MEDIUM resources are usually LOW (tags, minor config)
        elif "update" in actions:
            return "LOW"
        # Create is still MEDIUM
        return "MEDIUM"
    else:
        return "LOW"


def lambda_handler(event, context):
    """Process SNS message with drift details and classify severity."""
    print(f"Received event: {json.dumps(event)}")

    for record in event.get("Records", []):
        # SNS message is in the SNS record
        sns_message = record.get("Sns", {}).get("Message", "{}")

        try:
            drift_data = json.loads(sns_message)
        except json.JSONDecodeError:
            print(f"Failed to parse SNS message: {sns_message}")
            continue

        timestamp = drift_data.get("timestamp", datetime.now(timezone.utc).isoformat())
        project = drift_data.get("project", "unknown")
        changes = drift_data.get("changes", [])

        # Classify each change
        classified = {"HIGH": [], "MEDIUM": [], "LOW": []}

        for change in changes:
            address = change.get("address", "unknown")
            resource_type = change.get("type", "unknown")
            actions = change.get("actions", [])

            severity = classify_change(resource_type, actions)
            classified[severity].append({
                "address": address,
                "type": resource_type,
                "actions": actions,
            })

        # Build summary
        summary = {
            "timestamp": timestamp,
            "project": project,
            "total_changes": len(changes),
            "high_count": len(classified["HIGH"]),
            "medium_count": len(classified["MEDIUM"]),
            "low_count": len(classified["LOW"]),
            "classified": classified,
        }

        # Log the classified drift
        print(f"Drift classification: {json.dumps(summary, indent=2)}")

        # A remediation build runs a full terraform apply, so it is safe to
        # start only when every detected change is LOW and none is a deletion.
        all_changes_are_safe = (
            bool(changes)
            and len(classified["LOW"]) == len(changes)
            and all(
                "delete" not in change.get("actions", [])
                for change in classified["LOW"]
            )
        )

        action_taken = "manual_review"
        status = "CLASSIFIED"
        remediation_build_id = None

        if all_changes_are_safe:
            print(
                f"Triggering remediation for {len(changes)} LOW severity "
                "changes (excluding deletions)"
            )
            try:
                response = codebuild.start_build(
                    projectName=os.environ.get(
                        "REMEDIATION_PROJECT_NAME",
                        "terraform-drift-remediation",
                    )
                )
                action_taken = "remediation_triggered"
                status = "REMEDIATION_STARTED"
                remediation_build_id = response["build"]["id"]
                print(f"Remediation build started: {remediation_build_id}")
            except Exception as error:
                print(f"Failed to start remediation build: {error}")
                action_taken = "remediation_failed"
                status = "REMEDIATION_FAILED"
        else:
            print(
                "No safe auto-remediation: all changes must be LOW severity "
                "and must not include deletions"
            )

        item = {
            "project": project,
            "timestamp": timestamp,
            "drift_count": len(changes),
            "high_count": len(classified["HIGH"]),
            "medium_count": len(classified["MEDIUM"]),
            "low_count": len(classified["LOW"]),
            "changes": classified,
            "action_taken": action_taken,
            "status": status,
        }

        if remediation_build_id:
            item["remediation_build_id"] = remediation_build_id

        drift_table.put_item(Item=item)
        print(f"Saved drift event to DynamoDB: {project}/{timestamp}")

    return {"statusCode": 200, "body": "Drift classified"}
