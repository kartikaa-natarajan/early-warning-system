import json
import os
import time
import uuid
import boto3

dynamodb = boto3.resource("dynamodb")
sns = boto3.client("sns")
table = dynamodb.Table(os.environ["TABLE_NAME"])


def lambda_handler(event, context):
    body = json.loads(event.get("body") or "{}")
    alert_id = str(uuid.uuid4())
    received_at = int(time.time() * 1000)  # milliseconds

    item = {
        "alert_id": alert_id,
        "message": body.get("message", "No message"),
        "severity": body.get("severity", "info"),
        "received_at": received_at,
    }

    table.put_item(Item=item)

    sns.publish(
        TopicArn=os.environ["TOPIC_ARN"],
        Subject=f"[{item['severity'].upper()}] Early warning alert",
        Message=item["message"],
        MessageAttributes={
            "severity": {"DataType": "String", "StringValue": item["severity"]}
        },
    )

    return {
        "statusCode": 200,
        "body": json.dumps({"alert_id": alert_id, "received_at": received_at}),
    }