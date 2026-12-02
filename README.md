# Event-driven file pipeline (S3 → EventBridge → Lambda / Fargate → DynamoDB)

Upload a file to S3, and AWS takes care of the rest:

- **Small file** (under 10 MB) → EventBridge calls a **Lambda** → it reads the file, works out its details, saves them to **DynamoDB**. Done in about a second.
- **Big file** (10 MB or more) → EventBridge starts an **ECS Fargate task** → a container downloads the file, does the heavy work (hash, and for videos: duration, resolution, codec via `ffprobe`), saves the result to **DynamoDB**, then stops.

Nothing runs (and nothing costs money) while no one is uploading.

```mermaid
flowchart LR
    U[User] -->|upload to uploads/| S3[(S3 bucket)]
    S3 -->|Object Created event| EB{EventBridge}
    EB -->|size < 10 MB| L[Lambda<br/>quick metadata]
    EB -->|size >= 10 MB| F[ECS Fargate task<br/>heavy processing]
    L --> D[(DynamoDB<br/>files table)]
    F --> D
```

## What's in the repo

| Path | What it does |
|---|---|
| `terraform/storage.tf` | S3 bucket (with EventBridge switched on) and DynamoDB table |
| `terraform/eventbridge.tf` | Two rules that split traffic by file size, plus the Fargate target |
| `terraform/lambda.tf` | Lambda function and its permissions |
| `terraform/fargate.tf` | ECR repo, ECS cluster, task definition, roles, security group |
| `lambda/handler.py` | Lambda code for small files |
| `worker/` | Fargate container (Python + ffmpeg) for big files |
| `.github/workflows/` | `deploy`, `test`, `destroy` pipelines |

## How the routing works

S3 sends every upload to EventBridge. Each event carries the file's **size**. Two rules look at it:

```json
"size": [{ "numeric": ["<",  10485760] }]   → Lambda
"size": [{ "numeric": [">=", 10485760] }]   → Fargate
```

For Fargate, EventBridge copies the bucket name and file key out of the event and passes them to the container as `BUCKET` and `KEY` environment variables (the `input_transformer` block).

## One-time setup

You need two things in AWS. If you already set these up for another project (like the EKS one), you can reuse them.

1. **An S3 bucket for Terraform state** — any name, e.g. `pankaj-tf-state-<something>`.
2. **An IAM role GitHub Actions can assume (OIDC)** — trusted for this repo, with permission to create S3, DynamoDB, Lambda, ECS, ECR, EventBridge, IAM roles, CloudWatch Logs and security groups. For a personal practice account, `AdministratorAccess` is the easy option.

Then in GitHub → repo **Settings → Secrets and variables → Actions**, add:

| Secret | Value |
|---|---|
| `AWS_ROLE_ARN` | ARN of the role from step 2 |
| `TF_STATE_BUCKET` | Name of the bucket from step 1 |

The region is set to `ap-south-1` (Mumbai) in the workflow files; change `AWS_REGION` there if you want another.

## Run it (all from the browser, no local tools)

1. **Deploy** — push to `main`, or Actions → *Deploy* → *Run workflow*. It creates everything, then builds and pushes the worker image.
2. **Test** — Actions → *Test the pipeline* → *Run workflow*. It uploads a small CSV and a 20 MB file, waits, and prints the DynamoDB rows. You should see one row with `processed_by = lambda` and one with `processed_by = fargate`.
3. **Try your own file** — upload anything to the bucket under `uploads/` from the S3 console (a phone video works nicely), then open the DynamoDB table → *Explore items*.
4. **Clean up** — Actions → *Destroy* → type `destroy`.

## Where to look when something goes wrong

- **Lambda logs:** CloudWatch → `/aws/lambda/file-pipeline-metadata`
- **Fargate logs:** CloudWatch → `/ecs/file-pipeline-worker`
- **Did the rule fire?** EventBridge → Rules → pick a rule → *Monitoring* tab (look at `Invocations` and `FailedInvocations`)
- **Fargate task never started?** ECS → cluster → *Tasks* → *Stopped* — the "stopped reason" usually says why (often: image not pushed yet, or no public IP).
- **Status in DynamoDB:** big files go `PROCESSING` → `DONE`, or `FAILED` with an `error` field.

## Ideas to extend it

- Add a **dead-letter queue** (SQS) on each EventBridge target so failed events aren't lost.
- Route by **file type** too (e.g. any `.mp4` goes to Fargate, whatever its size).
- Swap the 10 MB threshold for a different one: change `heavy_file_threshold_bytes` in `terraform/variables.tf`.
- Put the worker in **private subnets with VPC endpoints** instead of a public IP (more secure, closer to production).
- Use **Step Functions** if the heavy work grows into several steps.
