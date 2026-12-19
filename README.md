# Serverless Early-Warning Alert System

A serverless AWS pipeline that receives alerts through an HTTP API, stores them, and notifies subscribers. It is a small working version of the kind of system analysed in my paper, *Analytical Modeling of Delay and Throughput in Cloud-Based Early Warning Systems*. All infrastructure is provisioned with Terraform and validated by a GitHub Actions workflow.

## Architecture
```mermaid
flowchart LR
    C([Client]):::client -->|POST /alert| A[API Gateway]:::apigw
    A --> L[Lambda receiver]:::lambda
    L --> D[(DynamoDB)]:::db
    L --> S[SNS topic]:::sns
    S -->|critical only| E([Email subscriber]):::client

    classDef client fill:#455A64,stroke:#263238,color:#ffffff
    classDef apigw fill:#8C4FFF,stroke:#5A2DB3,color:#ffffff
    classDef lambda fill:#ED7100,stroke:#A84F00,color:#ffffff
    classDef db fill:#3B48CC,stroke:#262F8F,color:#ffffff
    classDef sns fill:#E7157B,stroke:#9E0D55,color:#ffffff
    linkStyle default stroke:#888888,stroke-width:2px
```

1. A client sends `POST /alert` with a `message` and a `severity`.
2. The Lambda records the arrival time, stores the alert in DynamoDB, and publishes it to SNS.
3. SNS emails subscribers. A filter policy delivers only `critical` alerts, so low-severity alerts are stored without sending an email.

## Tech

AWS (API Gateway, Lambda, SNS, DynamoDB, IAM, CloudWatch), Terraform, Python, GitHub Actions.

## Design notes

- The Lambda's IAM role allows only three things: write to this table, publish to this topic, and write logs (least privilege).
- API Gateway needs an explicit `aws_lambda_permission` to invoke the function.
- The GitHub Actions workflow runs `terraform fmt -check`, `init` and `validate` on every push. It needs no AWS credentials.
- Terraform state, variable files and build artifacts are gitignored.

## Project structure

```
.
├── main.tf              # all AWS resources
├── variables.tf         # input variables (alert email)
├── outputs.tf           # prints the API URL
├── lambda/receiver.py   # Lambda function code
├── loadtest.py          # load-testing script
└── .github/workflows/terraform-validate.yml
```

## Load test results

Run from a laptop using `loadtest.py` (200 requests per run, region ap-south-1). Latency is the API response time seen by the client, not email delivery time.

| Concurrent clients | Success | Avg | Median | p95 | Max | Throughput |
|---|---|---|---|---|---|---|
| 1 | 200/200 | 200 ms | 138 ms | 1119 ms | 1248 ms | 5.0 alerts/s |
| 10 | 200/200 | 426 ms | 143 ms | 1427 ms | 3642 ms | 21.4 alerts/s |
| 20 | 198/200 | 618 ms | 173 ms | 3203 ms | 7219 ms | 18.1 alerts/s |

### Findings

- Throughput scaled about 4x from 1 to 10 clients, with a steady median latency.
- At 20 clients, throughput dropped, tail latency doubled, and 1% of requests (2 of 200) failed.
- CloudWatch's `Throttles` metric recorded 2 throttled invocations, matching the 2 failures. The cause is the account's Lambda concurrency limit of 10. In production I would request a quota increase and add client-side retries.
- The high p95 and max latencies are likely Lambda cold starts as concurrency rises. I did not measure this directly.
- Results include my laptop and home network, so they are indicative, not a formal benchmark.

## Problems I hit and how I fixed them

- **Commit and push failed with `src refspec main does not match any`.** I had typed `git add.` instead of `git add .`, so nothing was staged and the commit was empty. Adding the missing space fixed it.
- **Python was not recognised on Windows.** The `python` command was caught by a Microsoft Store shortcut. Using the `py` launcher ran the script.
- **Failures appeared at 20 concurrent clients.** I checked `aws lambda get-account-settings`, which showed a concurrency limit of 10, then confirmed with the CloudWatch `Throttles` metric that 2 invocations had been throttled.

## Screenshots

**CI pipeline passing**

![GitHub Actions run](docs/actions-green.png)

**Alert email received (critical alerts only)**

![Alert email](docs/alert-email.png)

**Alert stored in DynamoDB**

![DynamoDB record](docs/dynamodb-record.png)

**Load test: re-run at 10 concurrent clients**

![Load test output](docs/loadtest-results.png)

*Re-run at 10 concurrent clients. Figures vary between runs (network conditions, Lambda cold starts), so the table above reflects the original three runs.*

**CloudWatch: invocations (left axis) and throttled invocations (right axis) during the 20-client test**

![Lambda throttles](docs/cloudwatch-throttles.png)

*The 2 throttled invocations match the 2 failed requests in the 20-client run.*

## Limitations and next steps

- The API is public with no authentication. A production version would add API keys or an authorizer.
- Add SQS between SNS and a processing Lambda to measure true end-to-end delivery latency.
- Add a CloudWatch dashboard and alarms on latency and errors.
- Package the Lambda as a Docker image and deploy it through the pipeline.

## Deploy

Requires an AWS account, the AWS CLI configured, and Terraform installed.

```
terraform init
terraform apply -var="alert_email=you@example.com"
```

Confirm the subscription email from AWS, then send a test alert:

```
Invoke-RestMethod -Method Post -Uri "<api_url from terraform output>" -ContentType "application/json" -Body '{"message":"Flood warning in Zone 3","severity":"critical"}'
```

To remove everything and avoid charges:

```
terraform destroy -var="alert_email=you@example.com"
```
