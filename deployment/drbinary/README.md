# DrBinary's Chatwoot deployment

Chatwoot community edition on one EC2 instance, with RDS PostgreSQL 16 and an S3 bucket for attachments,
built by one CloudFormation stack. Adapted from mydocly's deployment (same template, rebranded; blank logo,
terms and privacy settings keep Chatwoot's defaults).

| | |
|---|---|
| Account / region | `960790376205`, `us-west-2`, in the region's default VPC `vpc-02f8554c73f0368c0` (created for Chatwoot on 2026-12-14, tagged `Project=chatwoot`) |
| Address | `https://chat.drbinary.ai` (DNS at Cloudflare) |
| Branding | Installation name `DrBinary Inbox`, brand `DrBinary`, brand link `https://drbinary.ai` (also the widget's) |
| Super admin | `admin@deepbits.com` (password generated, in Parameter Store) |
| Stack name | `chatwoot` (also the Parameter Store path `/chatwoot/`) |
| Cost | roughly USD 60 a month (t3a.medium, db.t4g.small, disk, Elastic IP); an estimate |

| File | What it is |
|---|---|
| `cloudformation.yaml` | Everything: ECR, S3 + IAM user, security groups, Elastic IP, RDS, instance, first install |
| `docker-compose.yaml`, `Caddyfile`, `deploy.sh` | What runs on the instance (copies are embedded in the template's user data: keep them identical) |
| `.env.example` | Every setting; the live `.env` is the SSM parameter `/chatwoot/env` |
| `build.sh` | Builds our own image from a release tag (with `enterprise/` removed) and pushes it to ECR |

## Deploy

1. Network: the default VPC `vpc-02f8554c73f0368c0` (made with `aws ec2 create-default-vpc --region us-west-2`;
   kept apart from `drcloud-dev-vpc` on purpose). Instance in `subnet-072d4828753d3a2b5` (us-west-2a); database
   subnet group over `subnet-072d4828753d3a2b5` (2a) and `subnet-0bb2bf742feef3d7f` (2b). The database is not
   publicly accessible and only the instance's security group may reach it. Don't delete this VPC while the
   stack exists.

2. Create the stack. AMI: latest Amazon Linux 2023
   (`aws ssm get-parameter --region us-west-2 --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text`).

   ```bash
   aws cloudformation create-stack --region us-west-2 --stack-name chatwoot \
     --template-body file://deployment/drbinary/cloudformation.yaml \
     --capabilities CAPABILITY_IAM --on-failure DO_NOTHING --tags Key=Project,Value=chatwoot \
     --parameters ParameterKey=ChatDomain,ParameterValue=chat.drbinary.ai \
       ParameterKey=SuperAdminEmail,ParameterValue=admin@deepbits.com \
       ParameterKey=VpcId,ParameterValue=vpc-02f8554c73f0368c0 \
       ParameterKey=InstanceSubnetId,ParameterValue=subnet-072d4828753d3a2b5 \
       ParameterKey=DatabaseSubnetIds,ParameterValue='subnet-072d4828753d3a2b5\,subnet-0bb2bf742feef3d7f' \
       ParameterKey=ImageId,ParameterValue=<ami>
   ```

3. **While the database is created (~10 min)**, add an `A` record `chat` → the Elastic IP in the `drbinary.ai`
   zone at Cloudflare, **DNS only (grey cloud), not proxied**: the instance checks that the name resolves to its
   own address, and Caddy gets its own Let's Encrypt certificate. The instance waits up to 20 minutes for it before Caddy requests the certificate.

   ```bash
   aws cloudformation describe-stack-resource --region us-west-2 --stack-name chatwoot \
     --logical-resource-id ElasticIp --query StackResourceDetail.PhysicalResourceId --output text
   ```

4. The stack completes when `/health` passes. Credentials (SecureString, `us-west-2`):

   ```bash
   aws ssm get-parameter --region us-west-2 --name /chatwoot/super-admin-password --with-decryption --query Parameter.Value --output text
   aws ssm get-parameter --region us-west-2 --name /chatwoot/platform-token --with-decryption --query Parameter.Value --output text
   ```

   Also under `/chatwoot/`: `env`, `secret-key-base`, `redis-password`. The database password and the S3 user's
   secret key are in Secrets Manager (stack outputs).

## Operating it

No SSH; use SSM (`aws ssm start-session --region us-west-2 --target <instance id>`, needs the Session Manager
plugin, or `aws ssm send-command ... --document-name AWS-RunShellScript`). On the instance, in `/opt/chatwoot`:

| To | Run |
|---|---|
| State / logs | `docker compose ps`, `docker compose logs --tail 200 rails` |
| Rails console | `docker compose exec rails bundle exec rails console` |
| Change a setting | Edit `/chatwoot/env` in Parameter Store, then fetch and redeploy (below) |

```bash
cd /opt/chatwoot && umask 077
aws ssm get-parameter --region us-west-2 --name /chatwoot/env --with-decryption --query Parameter.Value --output text > .env
./deploy.sh
```

Settings that are also installation configs (Super Admin → Settings) are read from the database first; change them there.

## Upgrade

Take an RDS snapshot, set `CHATWOOT_IMAGE` in `/chatwoot/env` to the new tag, fetch and redeploy. To use our own
image: `deployment/drbinary/build.sh <release tag> <RepositoryUri output>` (needs upstream's tags in this repo),
then set its printed tag as `CHATWOOT_IMAGE`.

## Not set up

- Outbound email: SES in this account is in the sandbox. Verify `drbinary.ai`, request production access, create
  SMTP credentials, add `SMTP_*` and `MAILER_SENDER_EMAIL` to `/chatwoot/env`.
- Monitoring/alarms, Multi-AZ database.

## Taking it down

Turn off the instance's termination protection and the database's deletion protection, then delete the stack. The
database leaves a final snapshot; the bucket and the ECR repository are kept; delete `/chatwoot/*` parameters by hand.
