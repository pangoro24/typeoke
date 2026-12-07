"""AWS components diagram of the Typeoke backend (spec 002 design).

Usage: python scripts/diagrams/architect_components.py [--png <path>]
Writes docs/architect_components.drawio; with --png also renders the PNG (headless Chrome or Edge).
"""

import sys
from pathlib import Path

from drawio_lib import Diagram

DOCS = Path(__file__).resolve().parents[2] / "docs"
W, H = 2900, 2560
d = Diagram("Typeoke AWS components", W, H)
d.title_bar(
    "Typeoke backend - AWS components (dev and prod, one stack per environment)", draft="spec 002"
)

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
)
d.container("ident", 430, 230, 520, 240, "Identity", kind="stack", title="bottom")
d.container("api", 430, 560, 520, 260, "API", kind="stack", title="bottom")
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
d.container("data", 1700, 870, 400, 300, "Data (in the stack)", kind="stack", title="bottom")
d.container(
    "sec",
    1700,
    1220,
    400,
    360,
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
    "Cross-cutting: observability, cost, keys, roles, delivery",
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
    "apigw",
    560,
    670,
    "api_gateway",
    "integ",
    "apig-useast1-typeoke-&lt;env&gt;<br>authorizer apiga-...-jwt-&lt;env&gt;",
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
    "tb-useast1-typeoke-data-&lt;env&gt;<br>on demand, PITR, CMK, TTL",
)
d.icon("ssm", DX, 1340, "systems_manager", "mgmt", "SSM SecureString x3<br>encrypted with the CMK")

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
BY = 1800
d.icon(
    "logs", 540, BY, "cloudwatch_2", "mgmt", "CloudWatch Logs<br>30 d dev, 90 d prod", lab="above"
)
d.icon(
    "alarms",
    800,
    BY,
    "cloudwatch_2",
    "mgmt",
    "5 alarms<br>tokens, 5xx, errors, throttles",
    lab="above",
)
d.icon("sns", 1080, BY, "sns", "integ", "sns-...-alerts-&lt;env&gt;<br>email", lab="above")
d.icon(
    "budget",
    1340,
    BY,
    "budgets_2",
    "mgmt",
    "bdg-...-monthly-&lt;env&gt;<br>dev 10 USD",
    lab="above",
)
d.icon("kms", 1600, BY, "key_management_service", "sec", "KMS CMK<br>table, SSM, SNS", lab="above")
d.icon(
    "iam",
    1860,
    BY,
    "identity_and_access_management",
    "sec",
    "5 IAM roles<br>one per function",
    lab="above",
)
d.icon("cfn", 2120, BY, "cloudformation", "mgmt", "SAM stack<br>deployed in spec 003", lab="above")

# ---- arrows --------------------------------------------------------------------------------
d.edge("player", "cog", (1, 0.25), (0, 0.5), [(280, 740), (280, 330)], num=1, lp=0.4)
d.edge("player", "apigw", (1, 0.75), (0, 0.5), [(320, 780), (320, 670)], num=2, lp=0.5)
d.edge("apigw", "cog", (0.5, 0), (0.5, 1), num=3, kind="trust")
d.edge("api", "fns", (1, (700 - 560) / 260), (0, (700 - 520) / 1060), num=4)
d.edge("fResolve", "youtube", (0.25, 0), (0, 0.5), [(1230, 345)], num=5, lp=0.3)
d.edge("fResolve", "lrclib", (0.75, 0), (0, 0.5), [(1270, 485)], num=6, lp=0.3)
d.edge("fResolve", "bedrock", (1, 0.5), (0, 0.5), num=7, lp=-0.3)
d.edge("fns", "table", (1, (980 - 520) / 1060), (0, 0.5), num=8)
d.edge("fns", "ssm", (1, (1340 - 520) / 1060), (0, 0.5), num=9)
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
    [(352, 1715), (352, 1600), (2060, 1600), (2060, 1340)],
    num=15,
    kind="external",
    lp=-0.2,
)
d.edge(
    "owner", "cog", (0.042, 0), (0.25, 0), [(70, 140), (540, 140)], num=16, kind="external", lp=0.6
)
d.edge("alarms", "sns", (1, 0.5), (0, 0.5), num=12, kind="alert")
d.edge(
    "sns", "owner", (0.5, 1), (0.5, 1), [(1080, 1935), (180, 1935)], num=13, kind="alert", lp=0.3
)
d.edge(
    "budget",
    "owner",
    (0.5, 1),
    (0.2, 1),
    [(1340, 1955), (108, 1955)],
    num=14,
    kind="alert",
    lp=-0.3,
)

# ---- legend --------------------------------------------------------------------------------
items = [
    (None, "Sign-in and API"),
    (
        1,
        "The app signs in directly at the Cognito public endpoint (USER_PASSWORD_AUTH, new-password challenge, forgot "
        "password, refresh, revoke) over HTTPS with the public client ID.",
    ),
    (
        2,
        "The app calls the HTTP API over HTTPS with the access token as Bearer; CORS allow-list, stage and route throttling.",
    ),
    (
        3,
        "The JWT authorizer apiga-useast1-typeoke-jwt-&lt;env&gt; (explicit resource, on every route) validates issuer and client ID against the user pool keys before any function runs.",
    ),
    (
        4,
        "Each of the seven /v1 routes invokes one of the five functions through its integration; the integration timeout is the function timeout + 2 to 3 s, at most 30 s.",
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
        "resolve makes one Bedrock Converse call through the tagged application inference profile of the stack (maxTokens 150, forced tool, output validated in code).",
    ),
    (
        8,
        "Every function reads and writes its own key range of the single table (keys from the token sub).",
    ),
    (
        9,
        "resolve and voucher read their SecureString parameters (YouTube key, voucher hash key, LRCLIB key), decrypted with the CMK through SSM.",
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
        "Alarms (Bedrock tokens per day, API 5xx, Lambda errors/throttles, table throttles) publish ALARM and OK to the TLS-only, CMK-encrypted SNS topic.",
    ),
    (13, "SNS emails the owner (address from a GitHub secret, never in a file)."),
    (14, "The budget emails the owner at 80 % and 100 % of actual spend."),
    (
        15,
        "The owner creates the three SecureString values with the project CMK (spec 003); the voucher script reads "
        "the hash key.",
    ),
    (16, "The owner creates players with the Cognito admin API (no self sign-up)."),
]
notes = [
    "Names: fnc-useast1-typeoke-&lt;function&gt;-&lt;env&gt;, iamr-useast1-typeoke-&lt;function&gt;-&lt;env&gt;; full list in "
    "docs/architecture.md, Resource inventory.",
    "Not in this spec: S3 web bucket and CloudFront (spec 003), custom domain (FUT-02), WAF (HTTP APIs do not support it), "
    "VPC (none). Lambda and API logs go to CloudWatch Logs; the logs, KMS and IAM links are not drawn arrow by arrow.",
    "Prod only (IsProd): AWS Backup vault and daily plan, Retain on key, table and pool, deletion protection, KMS 30-day window, X-Ray on Lambda, Contributor Insights.",
    "Box colours: orange = resources of the SAM stack; grey dashed = outside the stack (regional service, owner-created or third party). The Bedrock box is grey because the model is the regional service; the inference profile inside it is a stack resource.",
]
d.h = d.legend(40, 2050, W - 80, items, notes) + 40  # canvas ends below the legend

png = sys.argv[sys.argv.index("--png") + 1] if "--png" in sys.argv else False
d.write(DOCS, "architect_components", png=png)
