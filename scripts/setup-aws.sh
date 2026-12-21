#!/usr/bin/env bash
# One-time AWS setup for the /admin panel. Run it in AWS CloudShell
# (AWS console → the ">_" icon in the top bar), signed in as an account admin.
#
#   1. Checks the DynamoDB table and S3 bucket look the way the admin code expects.
#   2. Gives the website's IAM user permission to edit content and upload files.
#   3. Adds a CORS rule so the browser can upload to the bucket (existing rules are kept).
#   4. Optionally generates ADMIN_PASSWORD_HASH and ADMIN_SESSION_SECRET.
#
# Nothing is changed until you confirm. Safe to run more than once.
set -euo pipefail

POLICY_NAME="website-admin-panel"

ask() { # ask VAR "Question" [default]
    local __var=$1 __q=$2 __def=${3:-} __ans
    if [[ -n $__def ]]; then read -r -p "$__q [$__def]: " __ans; else read -r -p "$__q: " __ans; fi
    __ans=${__ans:-$__def}
    if [[ -z $__ans ]]; then echo "  (required)"; ask "$__var" "$__q" "$__def"; return; fi
    printf -v "$__var" '%s' "$__ans"
}
fail() { echo; echo "✗ $*" >&2; exit 1; }
ok() { echo "  ✓ $*"; }

echo "These are the same values as the website's environment variables (e.g. in Vercel → Settings → Environment Variables)."
echo
ask REGION     "AWS_REGION"                                   "${AWS_REGION:-}"
ask TABLE      "DYNAMO_TABLE_NAME"
ask BUCKET     "S3_BUCKET_NAME"
ask ACCESS_KEY "AWS_ACCESS_KEY_ID (the key ID only, NOT the secret)"
ask ORIGINS    "Website address(es), comma-separated, e.g. https://example.com,https://www.example.com"
export AWS_DEFAULT_REGION=$REGION

echo
echo "Checking…"

# --- DynamoDB table -------------------------------------------------------------
TABLE_JSON=$(aws dynamodb describe-table --table-name "$TABLE" --output json 2>&1) \
    || fail "Couldn't find table '$TABLE' in $REGION: $TABLE_JSON"
TABLE_CHECK=$(python3 -c '
import json, sys
t = json.load(sys.stdin)["Table"]
pk = [k["AttributeName"] for k in t["KeySchema"] if k["KeyType"] == "HASH"][0]
sk = [k["AttributeName"] for k in t["KeySchema"] if k["KeyType"] == "RANGE"]
gsis = [g["IndexName"] for g in t.get("GlobalSecondaryIndexes", [])]
problems = []
if pk != "id" or sk:
    problems.append("its key is " + "+".join([pk] + sk) + ", but the admin code expects a single key named \"id\"")
if "type-order-index" not in gsis:
    problems.append("it has no \"type-order-index\" index")
print("; ".join(problems))
print(t["TableArn"])
' <<<"$TABLE_JSON")
TABLE_PROBLEMS=$(sed -n 1p <<<"$TABLE_CHECK")
TABLE_ARN=$(sed -n 2p <<<"$TABLE_CHECK")
[[ -z $TABLE_PROBLEMS ]] || fail "Table '$TABLE': $TABLE_PROBLEMS. Don't continue; send this message to whoever maintains the code."
ok "table $TABLE (key \"id\", index \"type-order-index\")"

# --- S3 bucket ------------------------------------------------------------------
aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1 || fail "Couldn't access bucket '$BUCKET'."
ok "bucket $BUCKET"

# --- IAM user behind the website's access key -------------------------------------
KEY_JSON=$(aws iam get-access-key-last-used --access-key-id "$ACCESS_KEY" --output json 2>&1) \
    || fail "Couldn't look up access key $ACCESS_KEY: $KEY_JSON"
IAM_USER=$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("UserName",""))' <<<"$KEY_JSON")
[[ -n $IAM_USER ]] || fail "Access key $ACCESS_KEY doesn't belong to an IAM user in this account."
ok "website runs as IAM user '$IAM_USER'"

# --- Build the policy and the merged CORS config ------------------------------------
POLICY=$(TABLE_ARN=$TABLE_ARN BUCKET=$BUCKET python3 -c '
import json, os
t, b = os.environ["TABLE_ARN"], os.environ["BUCKET"]
print(json.dumps({
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "AdminContent", "Effect": "Allow",
     "Action": ["dynamodb:Query", "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"],
     "Resource": [t, t + "/index/type-order-index"]},
    {"Sid": "AdminFiles", "Effect": "Allow",
     "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
     "Resource": ["arn:aws:s3:::%s/projects/*" % b, "arn:aws:s3:::%s/sounds/*" % b]},
  ],
}, indent=2))')

EXISTING_CORS=$(aws s3api get-bucket-cors --bucket "$BUCKET" --output json 2>/dev/null || echo '{"CORSRules": []}')
CORS_RESULT=$(ORIGINS=$ORIGINS python3 -c '
import json, os, sys
cfg = json.load(sys.stdin)
rules = cfg.get("CORSRules", [])
origins = sorted({o.strip().rstrip("/") for o in os.environ["ORIGINS"].split(",") if o.strip()})
covered = lambda o: any("POST" in r.get("AllowedMethods", []) and (o in r.get("AllowedOrigins", []) or "*" in r.get("AllowedOrigins", [])) for r in rules)
missing = [o for o in origins if not covered(o)]
if missing:
    rules.append({"ID": "admin-uploads", "AllowedOrigins": missing, "AllowedMethods": ["POST"],
                  "AllowedHeaders": ["*"], "MaxAgeSeconds": 3000})
print(", ".join(missing) if missing else "")
print(json.dumps({"CORSRules": rules}))
' <<<"$EXISTING_CORS")
CORS_NEW_ORIGINS=$(sed -n 1p <<<"$CORS_RESULT")
NEW_CORS=$(sed -n 2p <<<"$CORS_RESULT")

# --- Confirm and apply ------------------------------------------------------------
echo
echo "About to:"
echo "  • attach inline policy '$POLICY_NAME' to IAM user '$IAM_USER' (edit/delete content in $TABLE,"
echo "    upload/delete files under $BUCKET/projects/ and $BUCKET/sounds/)"
if [[ -n $CORS_NEW_ORIGINS ]]; then
    echo "  • add a CORS rule to $BUCKET allowing uploads from: $CORS_NEW_ORIGINS (existing rules kept)"
else
    echo "  • (bucket CORS already allows uploads from these addresses — no change)"
fi
read -r -p "Go ahead? [y/N]: " CONFIRM
[[ $CONFIRM =~ ^[Yy] ]] || fail "Cancelled; nothing was changed."

aws iam put-user-policy --user-name "$IAM_USER" --policy-name "$POLICY_NAME" --policy-document "$POLICY"
ok "permissions added"
if [[ -n $CORS_NEW_ORIGINS ]]; then
    aws s3api put-bucket-cors --bucket "$BUCKET" --cors-configuration "$NEW_CORS"
    ok "upload CORS rule added"
fi

# --- Admin password ---------------------------------------------------------------
echo
read -r -p "Generate the admin password settings now? [Y/n]: " GEN
if [[ ! $GEN =~ ^[Nn] ]]; then
    python3 - <<'PY'
import getpass, hashlib, secrets, sys
pw = getpass.getpass("New admin password (min 12 characters, not shown): ")
if pw != getpass.getpass("Repeat password: "):
    sys.exit("Passwords don't match. Re-run the script to try again (the AWS part is already done).")
if len(pw) < 12:
    sys.exit("Please use at least 12 characters. Re-run the script to try again (the AWS part is already done).")
salt = secrets.token_bytes(16)
h = hashlib.scrypt(pw.encode(), salt=salt, n=16384, r=8, p=1, dklen=64)
print("\nAdd these two environment variables to the website's hosting settings, then redeploy:\n")
print(f"ADMIN_PASSWORD_HASH=scrypt:{salt.hex()}:{h.hex()}")
print(f"ADMIN_SESSION_SECRET={secrets.token_urlsafe(32)}")
PY
fi

echo
echo "Done."
