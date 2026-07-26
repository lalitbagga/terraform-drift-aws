
from decimal import Decimal
import json
import os
import boto3

dynamodb = boto3.resource("dynamodb")
table = dynamodb.Table(os.environ["DRIFT_EVENTS_TABLE"])

def json_serializer(value):
      if isinstance(value, Decimal):
          return int(value) if value % 1 == 0 else float(value)
      raise TypeError(f"Cannot serialize {type(value)}")

def lambda_handler(event, context):
      parameters = event.get("queryStringParameters") or {}
      project = parameters.get("project")

      if not project:
          return {
              "statusCode": 400,
              "headers": {"content-type": "application/json"},
              "body": json.dumps({
                  "error": "The project query parameter is required"
              }),
          }

      response = table.query(
          KeyConditionExpression="#project = :project",
          ExpressionAttributeNames={"#project": "project"},
          ExpressionAttributeValues={":project": project},
          ScanIndexForward=False,
      )

      return {
          "statusCode": 200,
          "headers": {"content-type": "application/json"},
          "body": json.dumps(
              {"events": response.get("Items", [])},
              default=json_serializer,
          ),
      }