"""Layered view of the Typeoke backend and app, as built (template.yaml), planned and not deployed.

Usage: python scripts/diagrams/architect_layers.py [--png <path>]
Writes docs/architect_layers.drawio; with --png also renders the PNG (headless Chrome or Edge).
"""

import sys
from pathlib import Path

from drawio_lib import Diagram

DOCS = Path(__file__).resolve().parents[2] / "docs"
W, H = 2700, 2000
d = Diagram("Typeoke layers", W, H)
d.title_bar("Typeoke - layered view (backend and signed-in app; planned, not deployed)")

# column grid: seven columns of 260 px with 60 px corridors
COL = [380 + i * 320 for i in range(7)]
NW, NH = 260, 110


def node(cid, col, y, title, role, stroke, span=1, dashed=False):
    d.node(cid, COL[col], y, NW + (span - 1) * 320, NH, title, role, stroke=stroke, dashed=dashed)


c = d.cat
L1, L2, L3, L4, L5 = 120, 340, 560, 820, 1080
d.lane("lClient", L1, 180, "Client<br>(browser, owner)", tint="user")
d.lane("lEdge", L2, 180, "Identity and API", tint="sec")
d.lane("lCompute", L3, 220, "Compute<br>Lambda python3.14 arm64", tint="compute")
d.lane("lData", L4, 180, "Data, AI and<br>third parties", tint="db")
d.lane("lPlat", L5, 180, "Platform<br>(cross-cutting)", tint="mgmt")

# client
node(
    "app",
    0,
    L1 + 35,
    "Flutter web app",
    "own sign-in screens, API client, game; tokens in memory and sessionStorage",
    c["user"],
    span=3,
)
node(
    "sim",
    4,
    L1 + 35,
    "Simulated server",
    "development builds only; Cognito and API formats",
    c["user"],
    dashed=True,
)
node(
    "owner",
    5,
    L1 + 35,
    "Owner workstation",
    "voucher script, users, SSM values",
    c["user"],
    span=2,
    dashed=True,
)

# identity and API
node("cog", 0, L2 + 35, "Cognito user pool", "admin-created users, public client", c["sec"])
node("api", 1, L2 + 35, "HTTP API /v1", "JWT authorizer, CORS, 7 routes", c["integ"])

# compute (group box around the five functions)
d.box(
    "fns",
    COL[0] - 20,
    L3 + 25,
    5 * 320 - 20,
    NH + 60,
    "",
    fill="#ffffff",
    stroke=c["compute"],
    dashed=True,
)
node("fDelete", 0, L3 + 55, "delete", "DELETE /v1/me", c["compute"])
node("fAccount", 1, L3 + 55, "account", "GET /v1/me, /v1/me/plays", c["compute"])
node("fSession", 2, L3 + 55, "session", "start, finish, scoring", c["compute"])
node("fVoucher", 3, L3 + 55, "voucher", "POST /v1/me/vouchers", c["compute"])
node("fResolve", 4, L3 + 55, "resolve", "POST /v1/songs/resolve", c["compute"])

# data, AI, third parties
node(
    "table",
    0,
    L4 + 35,
    "DynamoDB single table",
    "on demand, PITR 35 d, KMS CMK, TTL; prod: deletion protection",
    c["db"],
    span=3,
)
node("ssm", 3, L4 + 35, "SSM SecureString", "3 keys, owner-created, CMK", c["mgmt"])
node(
    "bedrock",
    4,
    L4 + 35,
    "Bedrock Nova Micro",
    "via inference profile bdrp-... (in the stack)",
    c["compute"],
)
node("youtube", 5, L4 + 35, "YouTube Data API", "metadata only (external)", "#b7791f", dashed=True)
node("lrclib", 6, L4 + 35, "LRCLIB", "synced lyrics (external)", "#b7791f", dashed=True)

# platform
node("logs", 0, L5 + 35, "CloudWatch", "6 log groups, 8 metrics, 5 alarms", c["mgmt"])
node("sns", 1, L5 + 35, "SNS + Budgets", "email alerts to the owner", c["integ"])
node("kms", 2, L5 + 35, "KMS CMK", "table, SSM, alert topic; rotation", c["sec"])
node("iam", 3, L5 + 35, "6 IAM roles", "5 functions + backup (prod)", c["sec"])
node("sam", 4, L5 + 35, "SAM stack", "planned, not deployed", c["mgmt"])
node("backup", 5, L5 + 35, "AWS Backup (prod only)", "daily table backup, 35 d", c["storage"])
node("xray", 6, L5 + 35, "X-Ray, Contributor Insights", "prod only: tracing, table", c["mgmt"])

# ---- flows ---------------------------------------------------------------------------------
x_cog, x_api = COL[0] + NW / 2, COL[1] + NW / 2
app_w = NW + 2 * 320
d.edge("app", "cog", ((x_cog - COL[0]) / app_w, 1), (0.5, 0), num=1)
d.edge("app", "api", ((x_api - COL[0]) / app_w, 1), (0.5, 0), num=2)
d.edge("api", "cog", (0, 0.5), (1, 0.5), num=3, kind="trust")
d.edge("api", "fns", (0.5, 1), ((x_api - COL[0] + 20) / (5 * 320 - 20), 0), num=4)
fns_w = 5 * 320 - 20
x_tab = COL[1] + NW / 2 + 160
d.edge(
    "fns", "table", ((x_tab - COL[0] + 20) / fns_w, 1), ((x_tab - COL[0]) / (NW + 640), 0), num=5
)
d.edge("fVoucher", "ssm", (0.5, 1), (0.5, 0), num=6)
d.edge("fResolve", "bedrock", (0.5, 1), (0.5, 0), num=7)
d.edge("fDelete", "cog", (0.5, 0), (0.5, 1), num=14)
yS = L4 - 20  # corridor between the compute and data lanes
d.edge("fResolve", "ssm", (0.2, 1), (0.8, 0), [(COL[4] + 0.2 * NW, yS), (COL[3] + 0.8 * NW, yS)], num=15)
yR1, yR2 = L3 + 55 + 35, L3 + 55 + 75
d.edge("fResolve", "youtube", (1, 35 / NH), (0.5, 0), [(COL[5] + NW / 2, yR1)], num=8, lp=-0.4)
d.edge("fResolve", "lrclib", (1, 75 / NH), (0.5, 0), [(COL[6] + NW / 2, yR2)], num=9, lp=-0.4)
d.edge("app", "sim", (1, 0.5), (0, 0.5), num=10, kind="external")
d.edge(
    "owner",
    "cog",
    (0.2, 0),
    (0, 0.5),
    [(COL[5] + 0.2 * (NW + 320), 100), (340, 100), (340, L2 + 35 + NH / 2)],
    num=11,
    kind="external",
    lp=0.3,
)
d.edge(
    "owner",
    "table",
    (1, 0.3),
    (0.8, 1),
    [(2620, L1 + 35 + 0.3 * NH), (2620, 1060), (COL[0] + 0.8 * (NW + 640), 1060)],
    num=12,
    kind="external",
    lp=0.2,
)
d.edge(
    "owner",
    "ssm",
    (1, 0.7),
    (0.5, 1),
    [(2600, L1 + 35 + 0.7 * NH), (2600, 1040), (COL[3] + NW / 2, 1040)],
    num=13,
    kind="external",
    lp=0.2,
)

items = [
    (
        1,
        "Sign-in directly at the Cognito public endpoint: password flow, first sign-in password change, reset, refresh, revoke.",
    ),
    (2, "API calls with the access token as Bearer; throttling per route: default 1 request/s, burst 2; sessions and account routes burst 3."),
    (
        3,
        "The JWT authorizer apiga-useast1-typeoke-jwt-&lt;env&gt; (its own resource, on all seven routes) validates the token against the user pool (issuer, client ID).",
    ),
    (4, "Each route invokes one function; the player identity is the token sub only."),
    (5, "All functions read and write their key ranges of the single table."),
    (6, "voucher reads the hash key SecureString from SSM."),
    (
        7,
        "resolve: one Converse call through the stack's application inference profile, forced tool, untrusted title and channel; output validated in code.",
    ),
    (8, "resolve reads video metadata (title, channel, duration, embeddable)."),
    (9, "resolve fetches synced lyrics, honoring Retry-After."),
    (
        10,
        "Development builds without configuration talk to the simulated server, which answers the Cognito and API wire formats; release builds do not contain it (release output check).",
    ),
    (11, "The owner creates players with the Cognito admin API."),
    (12, "The owner's voucher script writes VOUCHER items (named least-privilege profile)."),
    (13, "The owner creates the SecureString values with the CMK; the script reads the hash key."),
    (14, "delete signs the player out everywhere and deletes the Cognito user (admin APIs on the one pool)."),
    (15, "resolve reads the YouTube and LRCLIB key SecureStrings from SSM."),
]
notes = [
    "Status: built and tested in the template, planned and not deployed; the first dev deployment is the next stage.",
    "Platform services apply to every function and are not wired arrow by arrow. CloudWatch: API access log group "
    "and five function log groups (30 d dev, 90 d prod), eight custom metrics (namespace Typeoke), five alarms to SNS.",
    "Budget: filtered by service until the project-name tag is active, then by tag. Prod only: AWS Backup, X-Ray "
    "tracing, Contributor Insights and deletion protection on the table. Hosting (S3, CloudFront) is not built here.",
]
d.h = d.legend(40, L5 + 230, W - 80, items, notes) + 40

png = sys.argv[sys.argv.index("--png") + 1] if "--png" in sys.argv else False
d.write(DOCS, "architect_layers", png=png)
