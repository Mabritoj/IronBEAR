# IronBEAR CodePipeline: setup runbook

A CodePipeline (V2) that verifies and deploys `webapp/`: the app stack (`webapp/template.yaml`) and the website
(`webapp/website/`).

```
Source (push to main) -> Verify -> Approve (manual) -> Deploy
```

- **Verify** (`infrastructure/buildspec/verify.yml`) runs `sam validate --lint`, the website typecheck, lint, tests and
  production build, and `sam build`.
- **Approve** waits for you in the CodePipeline console. Set `EnableManualApproval=false` to skip it.
- **Deploy** (`infrastructure/buildspec/deploy.yml`) runs `sam deploy --role-arn <CfnDeployRoleArn>`, so CloudFormation
  creates the resources, not the CodeBuild role. It then builds `webapp/website/`, syncs it to the bucket in the stack's
  `WebsiteBucketName` output and invalidates `DistributionId`.

`webapp/samconfig.toml` is gitignored, so the pipeline passes every `sam deploy` setting from this stack's parameters.
Keep the two in line.

## Prerequisites

- AWS CLI v2 and SAM CLI.
- A CodeConnections connection with access to this GitHub repo, in `us-east-1`, status `Available`. The GitHub handshake
  can only be completed in the console. An existing connection works if its GitHub app can see this repo.
- The SAM deployment bucket, the domain and its Route53 hosted zone.
- The two CloudFormation roles, the permissions boundary and the IAM user policy from [`iam/`](iam/README.md). These need
  an admin identity.
- `codepipeline/` merged to `main`: the builds read their buildspecs from that branch.

## Step 1: Fill in `samconfig.toml`

```bash
cd codepipeline
cp samconfig.toml.example samconfig.toml
```

Replace every `<PLACEHOLDER>`.

> **`WebsiteBucketName` must be the bucket the live stack already uses.** Any other value makes CloudFormation replace
> the bucket. Read it from the stack before the PC's old policies are detached:
>
> ```bash
> aws cloudformation describe-stacks --stack-name ironbear --region us-east-1 \
>   --query "Stacks[0].Parameters" --output table
> ```

## Step 2: Deploy the pipeline stack

```bash
sam validate --lint --template-file template.yaml --region us-east-1
sam deploy --config-env prd
```

Review the changeset before you accept it.

## Step 3: First run

Creating the pipeline starts a run. Follow it and approve it in the CodePipeline console. On an existing `ironbear` stack,
Deploy updates it in place. In an empty account it also creates the certificate and distribution, which takes 15 to 25
minutes.

After that, every push to `main` starts a run that stops at Approve. "Release change" in the console starts one by hand.

## Day-2 operations

- To change stages, compute, IAM or parameters, edit `template.yaml` and run `sam deploy --config-env prd` again.
- Buildspecs and `install-deps.sh` need no redeploy: CodeBuild reads them from the source at run time.
- A **new app-stack parameter** goes in three places: a parameter plus a `DeployProject` environment variable in
  `template.yaml`, the `--parameter-overrides` in `deploy.yml`, and `samconfig.toml.example`.
- A **new nested stack** in `webapp/template.yaml` goes in `CodeBuildDeployRole`'s CloudFormation resources,
  `NestedStacks` in `iam/webapp-backend-policy.json` and `DeployAppStack` in `iam/codepipeline-boundary-policy.json`.
- To stop pushes from starting runs, redeploy with `SourceDetectChanges=false`.
- If a deploy fails on a permission, the stack event names the action. Resource permissions belong to
  `ironbear-cfn-deployment` (app stack) or `ironbear-codepipeline-cfn-deployment` (this stack). Control-plane, S3 upload
  and invalidation permissions belong to `CodeBuildDeployRole` in this template **and** to its boundary.

## Teardown

Needs an admin identity: the PC's user can't delete stacks.

```bash
aws cloudformation delete-stack --stack-name ironbear-prd-pipeline --region us-east-1 \
  --role-arn arn:aws:iam::<YOUR_ACCOUNT_ID>:role/ironbear-codepipeline-cfn-deployment
```

The artifact bucket and build log group are `DeletionPolicy: Retain` and survive. Delete them by hand before recreating
the stack, because their names are fixed. The app stack (`ironbear`) is separate and is not touched.
