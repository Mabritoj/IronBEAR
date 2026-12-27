# CloudFormation deploy roles

Policies for the two CloudFormation execution roles and for the IAM user that deploys the pipeline. They are created by
hand, once, because they have to exist before the pipeline stack does.

| Role                                   | Deploys                                                       | Policies to attach                                                                                         |
| -------------------------------------- | ------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| `ironbear-cfn-deployment`              | `template.yaml`: the site's infrastructure and future backend | `ironbear-webapp-backend-policy`, `ironbear-webapp-frontend-policy`, `ironbear-webapp-backend-role-policy` |
| `ironbear-codepipeline-cfn-deployment` | `codepipeline/template.yaml`: the pipeline                    | `ironbear-codepipeline-policy`, `ironbear-codepipeline-role-policy`                                        |

Every policy is named `ironbear-` plus its file name.

| File                                | Covers                                                                                  |
| ----------------------------------- | --------------------------------------------------------------------------------------- |
| `trust-policy.json`                 | Trust policy of both roles: lets `cloudformation.amazonaws.com` assume them             |
| `webapp-backend-policy.json`        | Nested stacks, SAM artifacts, Lambda, the common layer, DynamoDB                        |
| `webapp-frontend-policy.json`       | Website bucket, CloudFront, ACM, Route53                                                |
| `webapp-backend-role-policy.json`   | Creating, editing and passing the Lambda function roles                                 |
| `webapp-boundary-policy.json`       | Permissions boundary: the most any Lambda function role can do. **Don't attach it**     |
| `codepipeline-policy.json`          | Pipeline, CodeBuild projects, artifact bucket, build logs                               |
| `codepipeline-role-policy.json`     | Creating, editing and passing the pipeline and CodeBuild roles                          |
| `codepipeline-boundary-policy.json` | Permissions boundary: the most any pipeline or CodeBuild role can do. **Don't attach it** |
| `iam-user-deployment-policy.json`   | Your IAM user: running `sam deploy` in `codepipeline/`, nothing else                    |

A role's effective permissions are what its own policies **and** its boundary both allow. CloudFormation can only create
or edit the pipeline and function roles while they carry their boundary, and no deploy role can remove a boundary or edit
a managed policy. Raising that limit is always a manual step.

There is no backend yet. Its policies are here so the first Lambda or table needs no IAM work; see "Adding the backend".

## Step 1: Fill in the placeholders

Run this from `codepipeline/iam/` in Git Bash, macOS or Linux, with the same values as `codepipeline/samconfig.toml`. The
output folder is gitignored (`*.local`).

```bash
ACCOUNT_ID=123456789012
HOSTED_ZONE_ID=Z0000000000000
WEBSITE_BUCKET=your-live-website-bucket
SAM_BUCKET=your-sam-deployments-bucket
CONNECTION_ARN=arn:aws:codeconnections:us-east-1:123456789012:connection/your-connection-id

mkdir -p rendered.local
for f in *.json; do
  sed -e "s|<YOUR_ACCOUNT_ID>|$ACCOUNT_ID|g" \
      -e "s|<YOUR_ROUTE53_HOSTED_ZONE_ID>|$HOSTED_ZONE_ID|g" \
      -e "s|<YOUR_WEBSITE_BUCKET>|$WEBSITE_BUCKET|g" \
      -e "s|<YOUR_SAM_DEPLOYMENTS_BUCKET>|$SAM_BUCKET|g" \
      -e "s|<CODECONNECTIONS_ARN>|$CONNECTION_ARN|g" "$f" > "rendered.local/$f"
done
grep -l '<' rendered.local/*.json   # should print nothing
```

## Step 2: Create the policies and the roles

Run this in the same shell, with an admin identity.

```bash
cd rendered.local

for r in ironbear-cfn-deployment ironbear-codepipeline-cfn-deployment; do
  aws iam create-role --role-name "$r" --assume-role-policy-document file://trust-policy.json
done

for p in webapp-backend-policy webapp-frontend-policy webapp-backend-role-policy webapp-boundary-policy \
  codepipeline-policy codepipeline-role-policy codepipeline-boundary-policy iam-user-deployment-policy; do
  aws iam create-policy --policy-name "ironbear-$p" --policy-document "file://$p.json"
done

# The two boundaries are not attached to anything here: the templates set them on the roles they create.
attach() { aws iam attach-role-policy --role-name "$1" --policy-arn "arn:aws:iam::$ACCOUNT_ID:policy/ironbear-$2"; }
attach ironbear-cfn-deployment webapp-backend-policy
attach ironbear-cfn-deployment webapp-frontend-policy
attach ironbear-cfn-deployment webapp-backend-role-policy
attach ironbear-codepipeline-cfn-deployment codepipeline-policy
attach ironbear-codepipeline-cfn-deployment codepipeline-role-policy

aws iam attach-user-policy --user-name <YOUR_IAM_USER> \
  --policy-arn "arn:aws:iam::$ACCOUNT_ID:policy/ironbear-iam-user-deployment-policy"
```

In the console instead: **IAM > Policies > Create policy > JSON** for each policy, then **IAM > Roles > Create role >
Custom trust policy** for each role, and attach the policies from the first table. Use the exact names.

| File                          | Setting            | Role                                   |
| ----------------------------- | ------------------ | -------------------------------------- |
| `samconfig.toml`              | `role_arn`         | `ironbear-cfn-deployment`              |
| `codepipeline/samconfig.toml` | `role_arn`         | `ironbear-codepipeline-cfn-deployment` |
| `codepipeline/samconfig.toml` | `CfnDeployRoleArn` | `ironbear-cfn-deployment`              |

To change a policy later, edit the file, render it again and publish a new version. IAM keeps at most five versions.

```bash
aws iam create-policy-version --set-as-default \
  --policy-arn "arn:aws:iam::$ACCOUNT_ID:policy/ironbear-webapp-frontend-policy" \
  --policy-document file://webapp-frontend-policy.json
```

## Step 3: Retire the old access

Do this after the first successful pipeline run.

1. Detach every older policy from the IAM user, and check its groups. **Until then the user is not restricted**: IAM adds
   policies together, so the scoped one changes nothing on its own.
2. The app stack used to deploy through another role. The pipeline's first deploy switches it to
   `ironbear-cfn-deployment`. Before deleting the old role, check that no other stack uses it:

   ```bash
   aws cloudformation describe-stacks --region us-east-1 \
     --query "Stacks[?RoleARN!=null].[StackName,RoleARN]" --output table
   ```

If a deploy reports `AccessDenied`, the stack event names the missing action: add it to the matching file and publish a
new version.

## What to know

- **The IAM user can only deploy the pipeline stack.** It can't deploy the app, start or approve the pipeline, or run the
  IAM commands above. Deploying the pipeline still gives it indirect control over the app, so protect its access key.
- **Names are exact on purpose.** Other `ironbear-` projects, such as `ironbear-agentcore`, share the account, so
  `ironbear-*` would reach their stacks and roles. `ProjectShortName` must be `ironbear-prd`, the app stack `ironbear`,
  and the SAM prefixes `ironbear` and `ironbear-prd-pipeline`.
- **Some statements are account-wide.** CloudFront distributions and ACM certificates get random IDs, so they can't be
  limited to IronBEAR by ARN.
- **No deletes for retained data.** Both S3 buckets are `DeletionPolicy: Retain`, and a table should be too, so neither
  role has `s3:DeleteBucket` or `dynamodb:DeleteTable`.
- **Function roles use a wider pattern.** SAM names them `ironbear-<LogicalId>Role-<random>`, so the policy has to match
  `ironbear-*FunctionRole-*`. `DenyAgentCoreRoles` keeps that away from the `ironbear-agentcore` roles.

## Adding the backend

Use these names, or the policies won't match:

| Resource       | Name                                                                                  |
| -------------- | ------------------------------------------------------------------------------------- |
| Function       | Logical ID ends in `Function`, `FunctionName` starts with `ironbear-webapp-`          |
| Function role  | `PermissionsBoundary` set to `ironbear-webapp-boundary-policy`, once, under `Globals` |
| Common layer   | `ironbear-webapp-common`                                                              |
| DynamoDB table | `ironbear-webapp`, in a nested stack with the logical ID `DynamoDbStack`              |

**API Gateway, Cognito and SES are left out on purpose.** HTTP APIs and user pools get random IDs, so their permissions
have to be account-wide, and would let this role change or delete Filacrypt's live API and user pool. Add them when the
app needs them: the statements are in Filacrypt's `webapp-backend-policy.json` and `webapp-frontend-policy.json`.

The pipeline's buildspecs also need esbuild, the backend `npm ci` steps and the backend tests.

## When to update these files

- A new nested stack: `NestedStacks` in `webapp-backend-policy.json` and `DeployAppStack` in `codepipeline-boundary-policy.json`.
- A new permission on a pipeline or CodeBuild role: `codepipeline-boundary-policy.json`.
- A new resource type, or a new feature on an existing one: add its actions to the policy of the role that deploys it.
- A new permission on a function role: `webapp-boundary-policy.json`.
- A new AWS managed policy on a function role: the condition of `AttachFunctionRoleManagedPolicy` in
  `webapp-backend-role-policy.json`, and its actions in `webapp-boundary-policy.json`.
