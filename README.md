# Uptime Kuma on AWS

[Uptime Kuma](https://github.com/louislam/uptime-kuma) running on AWS EC2
(`t4g.micro`, Ubuntu 24.04 arm64) behind nginx with a Let's Encrypt
certificate from certbot. Drop-in deployable for any single domain — set
your values in `.env` and run two scripts.

## Architecture

```text
                ┌──────────────────────── EC2 (t4g.micro, Ubuntu 24.04 arm64) ────────────────────────┐
client ──443─►  │  nginx (host)  ──proxy_pass──►  uptime-kuma container (127.0.0.1:3001)              │
client ──80──►  │  nginx (host)  ──redirect──►  443                                                   │
                │  certbot --nginx (host) ──renews─►  /etc/letsencrypt/                               │
                └──────────────────────────────────────────────────────────────────────────────────────┘
```

- nginx + certbot live on the host (cleanest Let's Encrypt story on Ubuntu).
- Uptime Kuma runs in Docker, bound to `127.0.0.1:3001` only — reachable
  only through nginx.
- Persistent data in `./data/` on the box (`/opt/uptime-kuma/data/`).

## Layout

```text
uptime-kuma/
├── README.md
├── .env.example
├── docker-compose.yml
├── infra/
│   └── cloudformation.yaml
├── nginx/
│   └── uptime-kuma.conf
└── scripts/
    ├── deploy-infra.sh   # local: CloudFormation deploy (reads .env)
    ├── deploy.sh         # local: rsync + remote bootstrap
    └── bootstrap.sh      # runs on EC2: nginx wire-up + compose up + certbot
```

## One-time deployment

> **A note on AWS credentials**
>
> Every `aws` command below targets whatever profile the AWS CLI picks up
> at the time. If you don't say otherwise, that's the **default** profile
> (`~/.aws/credentials` → `[default]`) or whatever `AWS_PROFILE` is set to
> in your shell — and that's usually **not** the account you want to
> deploy this to.
>
> Pick one of the following before running anything:
>
> - **Export it for the session** (recommended — keeps the commands below
>   copy-pasteable as-is):
>
>   ```bash
>   export AWS_PROFILE=<your-profile>     # e.g. ent_admin
>   export AWS_REGION=eu-central-1
>   ```
>
> - **Or append `--profile <your-profile>` to every `aws` command** in the
>   steps below. Same effect, more typing.
>
> Verify you're pointed at the right account before continuing:
>
> ```bash
> aws sts get-caller-identity
> ```

1. **Configure**

   ```bash
   cp .env.example .env
   ```

   Edit `.env` and set at least `DOMAIN` and `ACME_EMAIL`. `KEY_PAIR_NAME`
   and `STACK_NAME` have sensible defaults; change them if you'll run
   multiple status pages from the same AWS account. Leave `EC2_HOST` blank
   for now — you'll fill it in after step 3.

2. **Create an SSH key pair** (once per AWS region)

   The key pair name must match `KEY_PAIR_NAME` in `.env`.

   ```bash
   aws ec2 create-key-pair \
     --key-name "$(grep '^KEY_PAIR_NAME=' .env | cut -d= -f2)" \
     --query 'KeyMaterial' --output text \
     > ~/.ssh/uptime-kuma.pem
   chmod 400 ~/.ssh/uptime-kuma.pem
   ```

3. **Deploy the EC2 stack**

   ```bash
   ./scripts/deploy-infra.sh
   ```

   This reads `.env`, resolves your current public IPv4 for the SSH ingress
   rule, runs `aws cloudformation deploy`, and prints the stack outputs
   (including the Elastic IP) when it's done.

4. **Wire up `.env`** — copy the `PublicIp` value from the stack outputs
   into `EC2_HOST=` in `.env`.

5. **Point DNS** — create an `A` record for the `DOMAIN` you set in `.env`
   pointing at the Elastic IP. Verify with:

   ```bash
   dig +short "$(grep '^DOMAIN=' .env | cut -d= -f2)"
   ```

   Wait until it returns the EIP (typically <1 min on Cloudflare/Route53).

   > **Don't skip this step.** The next script requests a Let's Encrypt
   > certificate via the HTTP-01 challenge, which requires the A record to
   > be in place and resolving to this EIP. `bootstrap.sh` checks DNS
   > before invoking certbot and will abort with a clear message if it
   > isn't ready, but you'll save yourself a round-trip by waiting now.

6. **Deploy the app**

   ```bash
   ./scripts/deploy.sh
   ```

   This rsyncs the project to `/opt/uptime-kuma/` on the box and runs
   `bootstrap.sh` there, which wires up nginx, starts Uptime Kuma, and
   obtains the TLS certificate.

7. Open `https://<DOMAIN>` and create the admin account on first visit
   (do this immediately — the signup form is only shown until the first
   admin exists).

## Day-two operations

| Task | Command |
|---|---|
| Update infra | `./scripts/deploy-infra.sh` (idempotent — re-runs CloudFormation) |
| Update Uptime Kuma | `./scripts/deploy.sh` |
| SSH in | `ssh -i ~/.ssh/uptime-kuma.pem ubuntu@$EC2_HOST` |
| View logs | `ssh ... 'cd /opt/uptime-kuma && sudo docker compose logs -f'` |
| Backup data | `rsync` `/opt/uptime-kuma/data/` to S3 or local |
| Tear down | `aws cloudformation delete-stack --stack-name "$STACK_NAME"` |

certbot installs a systemd timer that auto-renews the certificate; nothing
to do day-to-day.

## Cost (eu-central-1, rough)

| Item | €/mo |
|---|---|
| t4g.micro on-demand | ~6 |
| gp3 root, 10 GB | ~0.80 |
| Elastic IP (attached to running instance) | 0 |
| Outbound traffic for status pings | cents |
| **Total** | **~7** |

## Security notes

- SSH ingress is locked to the `SshCidr` you pass into CloudFormation
  (defaulted to your current public IP at deploy time). Update it via a
  `cloudformation deploy` rerun if your home IP changes.
- IMDSv2 is required (`HttpTokens: required`) — kills the SSRF→credentials
  class of attacks.
- Uptime Kuma is bound to `127.0.0.1` only; the public internet can't
  reach it without going through nginx + TLS.
- The root EBS volume is encrypted.
