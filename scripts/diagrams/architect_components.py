"""AWS components diagram of the Typeoke backend, as built (template.yaml), planned and not deployed.

Usage: python scripts/diagrams/architect_components.py [--png <path>]
Writes docs/architect_components.drawio; with --png also renders the PNG (headless Chrome or Edge).
Icons come from the official AWS icon registry: set DIAGRAM_ICONS_DIR to its aws icons folder (the one that holds
index.json).
"""

import os
import sys
from pathlib import Path

from drawio_lib import Diagram

DOCS = Path(__file__).resolve().parents[2] / "docs"
ICONS = Path(os.environ.get("DIAGRAM_ICONS_DIR", ""))
if not os.environ.get("DIAGRAM_ICONS_DIR") or not (ICONS / "index.json").is_file():
    sys.exit(f"icon registry not found at {ICONS} (set DIAGRAM_ICONS_DIR)")

W, H = 2900, 2600
d = Diagram("Typeoke AWS components", W, H, icons_dir=ICONS)
d.title_bar(
    "Typeoke backend - AWS components (dev and prod, one stack per environment; planned, not deployed)"
)


def prod_only(cid, cx, top, bottom, half_w=95):
    """Dashed border that marks an icon and its label as prod only (condition IsProd)."""
    d.box(cid, cx - half_w, top, 2 * half_w, bottom - top, "", fill="none", stroke=d.cat["sec"], dashed=True)


# ---- containers ----------------------------------------------------------------------------
d.container(
    "acct",
    340,
    110,
    2040,
    1910,
    "AWS account (dev or prod) - no VPC: regional managed services only",
    kind="account",
    title="bottom",
)
d.container(
    "region",
    380,
    170,
    1960,
    1800,
    "Region us-east-1 - SAM stack stk-useast1-typeoke-&lt;env&gt;",
    kind="region",
    align="right",
    extra="spacingRight=14;",
)
d.container("ident", 430, 230, 520, 240, "Identity", kind="stack", title="bottom")
d.container("api", 430, 540, 520, 340, "API", kind="stack", title="bottom")
d.container(
    "fns",
    1080,
    520,
    560,
    1060,
    "Lambda functions<br>python3.14, arm64",
    kind="stack",
    title="bottom",
)
d.container(
    "ai",
    1700,
    520,
    400,
    300,
    "Bedrock service (model outside the stack);<br>inference profile in the stack",
    kind="external",
    title="bottom",
)
d.container("data", 1700, 870, 400, 440, "Data (in the stack)", kind="stack", title="bottom")
d.container(
    "sec",
    1700,
    1340,
    400,
    240,
    "Secrets (created by the owner,<br>outside the stack)",
    kind="external",
    title="bottom",
)
d.container(
    "band",
    430,
    1640,
    1860,
    270,
    "Cross-cutting: logs, metrics, alerts, cost, keys, roles, tracing, delivery",
    kind="band",
)
d.container(
    "ext", 2440, 230, 400, 360, "Third parties (internet, HTTPS)", kind="external", title="bottom"
)

# ---- actors --------------------------------------------------------------------------------
d.icon("player", 170, 760, "users", "user", "Player<br>Flutter web app")
d.box(
    "owner",
    60,
    1700,
    240,
    100,
    "Owner workstation<br>voucher script, user admin",
    fill="#f1f5f9",
    valign="middle",
    align="center",
    bold=False,
    fs=13,
)

# ---- identity and API ----------------------------------------------------------------------
d.icon(
    "cog",
    560,
    330,
    "cognito",
    "sec",
    "cgnp-useast1-typeoke-&lt;env&gt;<br>public client cgnc-...-web",
    lab="right",
)
d.icon(
    "authorizer",
    560,
    630,
    "api_gateway",
    "integ",
    "JWT authorizer<br>apiga-...-jwt-&lt;env&gt;",
    lab="right",
)
d.icon(
    "apigw",
    560,
    780,
    "api_gateway",
    "integ",
    "apig-useast1-typeoke-&lt;env&gt;<br>HTTP API, 7 routes",
    lab="right",
)

# ---- functions -----------------------------------------------------------------------------
FX = 1250
d.icon("fResolve", FX, 620, "lambda", "compute", "fnc resolve<br>POST songs/resolve")
d.icon("fSession", FX, 800, "lambda", "compute", "fnc session<br>start and finish")
d.icon("fAccount", FX, 980, "lambda", "compute", "fnc account<br>summary and history")
d.icon("fVoucher", FX, 1160, "lambda", "compute", "fnc voucher<br>redeem")
d.icon("fDelete", FX, 1340, "lambda", "compute", "fnc delete<br>account deletion")

# ---- data, AI, secrets ---------------------------------------------------------------------
DX = 1900
d.icon(
    "bedrock",
    DX,
    620,
    "bedrock",
    "compute",
    "bdrp-useast1-typeoke-resolve-&lt;env&gt;<br>inference profile (stack) -&gt; Nova Micro",
)
d.icon(
    "table",
    DX,
    980,
    "dynamodb",
    "db",
    "tb-useast1-typeoke-data-&lt;env&gt;<br>on demand, PITR 35 d, CMK, TTL",
)
BKY = 1180
prod_only("backupBox", DX, BKY - 50, BKY + 88)
d.icon("backup", DX, BKY, "backup", "storage", "AWS Backup (prod only)<br>vault + daily plan, 35 d")
d.icon("ssm", DX, 1420, "systems_manager", "mgmt", "SSM SecureString x3<br>encrypted with the CMK")

# ---- third parties -------------------------------------------------------------------------
d.box(
    "youtube",
    2480,
    300,
    320,
    90,
    "YouTube Data API v3<br>videos.list (metadata)",
    fill="#fff7e0",
    stroke="#b7791f",
    valign="middle",
    align="center",
    bold=False,
    fs=13,
)
d.box(
    "lrclib",
    2480,
    440,
    320,
    90,
    "LRCLIB /api/get<br>synced lyrics",
    fill="#fff7e0",
    stroke="#b7791f",
    valign="middle",
    align="center",
    bold=False,
    fs=13,
)

# ---- cross-cutting band (labels above, so arrows can leave from the bottom) ----------------
BY, BX0, BSTEP = 1800, 525, 205
BX = [BX0 + i * BSTEP for i in range(9)]
d.icon("accessLog", BX[0], BY, "cloudwatch-logs", "mgmt", "API access log group<br>30 d dev, 90 d prod", lab="above")
d.icon("fnLogs", BX[1], BY, "cloudwatch-logs", "mgmt", "5 function log groups<br>30 d dev, 90 d prod", lab="above")
d.icon("alarms", BX[2], BY, "cloudwatch_2", "mgmt", "5 alarms, 8 custom<br>metrics (Typeoke)", lab="above")
d.icon("sns", BX[3], BY, "sns", "integ", "sns-...-alerts-&lt;env&gt;<br>email, CMK, TLS only", lab="above")
d.icon("budget", BX[4], BY, "budgets_2", "mgmt", "bdg-...-monthly-&lt;env&gt;<br>by service, dev 10 USD", lab="above")
d.icon("kms", BX[5], BY, "key_management_service", "sec", "KMS CMK kms-...-data<br>table, SSM, alert topic", lab="above")
d.icon("iam", BX[6], BY, "identity_and_access_management", "sec", "6 IAM roles: 5 functions<br>+ backup (prod only)", lab="above")
prod_only("xrayBox", BX[7], BY - 88, BY + 48)
d.icon("xray", BX[7], BY, "aws-x-ray", "mgmt", "AWS X-Ray (prod only)<br>active tracing", lab="above")
d.icon("cfn", BX[8], BY, "cloudformation", "mgmt", "SAM stack<br>planned, not deployed", lab="above")

# ---- arrows --------------------------------------------------------------------------------
d.edge("player", "cog", (1, 0.25), (0, 0.5), [(280, 740), (280, 330)], num=1, lp=0.4)
d.edge("player", "apigw", (1, 0.75), (0, 0.5), [(320, 780)], num=2, lp=0.5)
d.edge("authorizer", "cog", (0.5, 0), (0.5, 1), num=3, kind="trust")
d.edge("api", "fns", (1, 0.5), (0, (710 - 520) / 1060), num=4, lp=-0.6)
d.edge("fResolve", "youtube", (0.25, 0), (0, 0.5), [(1230, 345)], num=5, lp=0.3)
d.edge("fResolve", "lrclib", (0.75, 0), (0, 0.5), [(1270, 485)], num=6, lp=0.3)
d.edge("fResolve", "bedrock", (1, 0.5), (0, 0.5), num=7, lp=-0.3)
d.edge("fns", "table", (1, (980 - 520) / 1060), (0, 0.5), num=8)
d.edge("fns", "ssm", (1, (1420 - 520) / 1060), (0, 0.5), num=9)
d.edge(
    "fDelete", "cog", (0, 0.5), (0.5, 0), [(1015, 1340), (1015, 260), (560, 260)], num=10, lp=0.2
)
d.edge(
    "owner",
    "table",
    (1, 0.45),
    (1, 0.5),
    [(368, 1745), (368, 1620), (2140, 1620), (2140, 980)],
    num=11,
    kind="external",
    lp=-0.6,
)
d.edge(
    "owner",
    "ssm",
    (1, 0.15),
    (1, 0.5),
    [(352, 1715), (352, 1600), (2060, 1600), (2060, 1420)],
    num=15,
    kind="external",
    lp=-0.2,
)
d.edge(
    "owner", "cog", (0.042, 0), (0.25, 0), [(70, 140), (540, 140)], num=16, kind="external", lp=0.6
)
d.edge("table", "backup", (1, 0.9), (1, 0.5), [(2040, 1011), (2040, BKY)], num=17, kind="replication", lp=0.2)
d.edge("alarms", "sns", (1, 0.5), (0, 0.5), num=12, kind="alert")
d.edge(
    "sns", "owner", (0.5, 1), (0.5, 1), [(BX[3], 1935), (180, 1935)], num=13, kind="alert", lp=0.3
)
d.edge(
    "budget",
    "owner",
    (0.5, 1),
    (0.2, 1),
    [(BX[4], 1955), (108, 1955)],
    num=14,
    kind="alert",
    lp=-0.3,
)

# ---- legend --------------------------------------------------------------------------------
items = [
    (None, "Sign-in and API"),
    (
        1,
        "The app signs in directly at the Cognito public endpoint (USER_PASSWORD_AUTH, first sign-in password "
        "change, forgot password, refresh, revoke) over HTTPS with the public client ID.",
    ),
    (
        2,
        "The app calls the HTTP API over HTTPS with the access token as Bearer; CORS allow-list (GET, POST, DELETE) "
        "and throttling per route: default 1 request/s, burst 2; sessions and account routes burst 3.",
    ),
    (
        3,
        "The JWT authorizer apiga-useast1-typeoke-jwt-&lt;env&gt; (its own resource, on all seven routes) validates "
        "issuer and client ID against the user pool keys before any function runs.",
    ),
    (
        4,
        "Each of the seven /v1 routes invokes one of the five functions through its integration; the integration "
        "timeout is the function timeout + 2 to 3 s, at most 30 s.",
    ),
    (None, "Song resolution and data"),
    (
        5,
        "resolve reads title, channel, duration and embeddable status from YouTube (API key from SSM).",
    ),
    (
        6,
        "resolve asks LRCLIB for synced lyrics with an identifying User-Agent and honors Retry-After.",
    ),
    (
        7,
        "resolve makes one Bedrock Converse call through the tagged application inference profile of the stack "
        "(maxTokens 150, forced tool, output validated in code).",
    ),
    (
        8,
        "Every function reads and writes its own key range of the single table (keys from the token sub).",
    ),
    (
        9,
        "resolve and voucher read their SecureString parameters (YouTube key, voucher hash key, LRCLIB key), "
        "decrypted with the CMK through SSM.",
    ),
    (
        10,
        "delete signs the player out everywhere and deletes the Cognito user (admin APIs on the one pool).",
    ),
    (None, "Owner and alerts"),
    (
        11,
        "The owner's voucher script writes VOUCHER items with the owner's named least-privilege profile.",
    ),
    (
        12,
        "Five alarms (Bedrock input and output tokens per day, API 5xx, Lambda errors and throttles, table "
        "throttles) publish ALARM and OK to the TLS-only, CMK-encrypted SNS topic.",
    ),
    (13, "SNS emails the owner (address from a NoEcho parameter, never in a file)."),
    (14, "The budget emails the owner directly at 80 % and 100 % of actual spend."),
    (
        15,
        "The owner creates the three SecureString values with the project CMK before the first deployment; the "
        "voucher script reads the hash key.",
    ),
    (16, "The owner creates players with the Cognito admin API (no self sign-up)."),
    (
        17,
        "Prod only: AWS Backup copies the table daily to vault bkv-useast1-typeoke-data-prod (plan "
        "bkp-useast1-typeoke-data-prod, 35 days) with the backup role.",
    ),
]
notes = [
    "Status: built and tested in the template, planned and not deployed; the first dev deployment is the next stage.",
    "Names: fnc-useast1-typeoke-&lt;function&gt;-&lt;env&gt;, iamr-useast1-typeoke-&lt;function&gt;-&lt;env&gt;; full "
    "list in docs/architecture.md, Resource inventory.",
    "Logs: the API access log group and the five function log groups keep 30 days in dev and 90 in prod (default "
    "encryption). Custom metrics: namespace Typeoke, eight names, one dimension. The logs, KMS, IAM and X-Ray links "
    "are not drawn arrow by arrow.",
    "KMS key policy: the five function roles, the owner role and (prod) the backup role through DynamoDB; resolve, "
    "voucher and the owner role through SSM; CloudWatch alarms to publish to the encrypted topic.",
    "Budget: filtered by service (8 services; prod adds AWS Backup and AWS X-Ray) until the project-name tag is "
    "active, then by tag.",
    "Prod only (IsProd, dashed red border): AWS Backup vault, plan, selection and role; X-Ray active tracing on the "
    "five functions; Contributor Insights and deletion protection on the table; Retain on key, table and pool; KMS "
    "30-day window.",
    "Not built here: S3 web bucket and CloudFront (hosting stage), custom domain (FUT-02), WAF (HTTP APIs do not "
    "support it), VPC (none).",
    "No official icon for the JWT authorizer: the API Gateway service icon is used. Dotted arrow: data copy (backup).",
    "Box colours: orange = resources of the SAM stack; grey dashed = outside the stack (regional service, "
    "owner-created or third party).",
]
d.h = d.legend(40, 2050, W - 80, items, notes) + 40  # canvas ends below the legend

png = sys.argv[sys.argv.index("--png") + 1] if "--png" in sys.argv else False
d.write(DOCS, "architect_components", png=png)
