# Site admin

`/admin` lets Max add, edit, reorder and delete **Projects** and **Sound design** entries
(titles and descriptions in French and English, plus the 3D model / video / audio file) without opening AWS.
Changes go live as soon as they're saved.

## One-time setup

### Easiest: run the setup script in AWS CloudShell (~5 minutes)

1. Sign in to the AWS console as an admin and open **CloudShell** (the `>_` icon in the top bar).
2. Copy the whole of [`scripts/setup-aws.sh`](scripts/setup-aws.sh). In CloudShell run `nano setup.sh`, paste,
   save with Ctrl+O, Enter, Ctrl+X, then run `bash setup.sh`.
3. Answer the questions. The values are the website's existing environment variables (`AWS_REGION`, `DYNAMO_TABLE_NAME`,
   `S3_BUCKET_NAME`, and the access key **ID**, never the secret) plus the site's address(es).

The script checks the table and bucket match what the admin code expects and shows what it will change.
**Nothing changes until you type `y`.** Then it:

- gives the website's IAM user permission to edit content and upload/delete files (inline policy `website-admin-panel`),
- adds a CORS rule so the browser can upload to the bucket. **Existing CORS rules are kept**: the 3D models
  rely on them to load, so never replace the bucket's CORS config wholesale.
- offers to generate the two admin password settings (below).

Finally, add `ADMIN_PASSWORD_HASH` and `ADMIN_SESSION_SECRET` to the hosting provider's environment variables
(Vercel: Project → Settings → Environment Variables) and **redeploy**, since env var changes only apply to new deployments.

Then go to `https://<site>/admin`, log in, and try adding, editing and deleting a test entry.

### Admin password settings

| Variable | What it is |
| --- | --- |
| `ADMIN_PASSWORD_HASH` | scrypt hash of the password. The password itself is never stored. |
| `ADMIN_SESSION_SECRET` | Random key used to sign login cookies. |

These come from the setup script, or locally from `npm run hash-password`.
To **change the password**, generate a new hash and replace `ADMIN_PASSWORD_HASH`.
To **log out every device** (e.g. if a laptop is lost), replace `ADMIN_SESSION_SECRET`.
If either variable is missing, the admin is disabled (the login page says so).

### Doing it by hand instead

**IAM:** attach this to the IAM user the site runs as (fill in region, account, table, bucket):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["dynamodb:Query", "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"],
      "Resource": [
        "arn:aws:dynamodb:REGION:ACCOUNT_ID:table/TABLE_NAME",
        "arn:aws:dynamodb:REGION:ACCOUNT_ID:table/TABLE_NAME/index/type-order-index"
      ]
    },
    {
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
      "Resource": ["arn:aws:s3:::BUCKET_NAME/projects/*", "arn:aws:s3:::BUCKET_NAME/sounds/*"]
    }
  ]
}
```

**CORS:** in S3 → bucket → Permissions → CORS, **add** this rule to the existing list (don't delete what's there):

```json
{
  "AllowedOrigins": ["https://your-domain.com"],
  "AllowedMethods": ["POST"],
  "AllowedHeaders": ["*"],
  "MaxAgeSeconds": 3000
}
```

Add `http://localhost:3000` to `AllowedOrigins` too if you want to test uploads locally.

## Assumptions about the data

- DynamoDB table (`DYNAMO_TABLE_NAME`) has partition key **`id`** (string), and a GSI **`type-order-index`**
  (partition `type`, sort `order`). New items get a random UUID as `id`.
- Files live in S3 (`S3_BUCKET_NAME`) at `projects/<file_name>` and `sounds/<file_name>`.
- Allowed files: projects `.glb` / `.mp4`, sounds `.mp3` / `.wav`, up to 250 MB.

## Security model

- **Password**: only an scrypt hash is stored; verification is constant-time.
- **Session**: an `HttpOnly`, `Secure`, `SameSite=Strict` cookie holding an expiry signed with HMAC-SHA256.
  It lasts 8 hours and can't be read by JavaScript or forged without `ADMIN_SESSION_SECRET`.
- **Every admin API route** checks the session server-side. `/admin` itself is server-rendered and redirects to login
  without a valid session.
- **CSRF**: besides `SameSite=Strict`, all write requests must come from the site's own `Origin` and be JSON.
- **Brute force**: 5 failed logins per IP per 15 min, and 50 site-wide per 15 min. This is in-memory, so it's
  per server instance. A strong password is the real protection.
- **Uploads**: presigned S3 POSTs valid 10 minutes, locked to one server-generated file name, one content type and
  a max size. Users can't choose the S3 key, so they can't overwrite other files.
- **Headers**: admin pages and APIs send `X-Frame-Options: DENY`, `noindex`, and `no-store`.

If more than one person ever needs access, or you want 2FA, swap the password login for AWS Cognito or
an OAuth provider. The rest of the admin can stay as is.
