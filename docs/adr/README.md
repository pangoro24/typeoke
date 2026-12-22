# Architecture decision records

Decisions taken for Typeoke, in the order they were made. Each record states its context, decision and consequences. The structure that results from them is in [../architecture.md](../architecture.md).

| ADR | Title | Status |
|---|---|---|
| [0001](0001-frontend-stack-flutter-web.md) | Frontend stack, Flutter web | Accepted (2026-11-19). Gate result NOT PASS; the owner kept Flutter web with the failures accepted |
| [0002](0002-no-youtube-audio-or-video-handling.md) | No handling of YouTube audio or video | Accepted (2026-11-19). Binding for every component |
| [0003](0003-lrclib-only-lyrics-source.md) | LRCLIB as the only lyrics source | Accepted (2026-11-19). For version 1 |
| [0004](0004-youtube-player-policy-compliance.md) | YouTube player policy compliance | Accepted (2026-11-19). To be re-read before any public launch |
| [0005](0005-aws-sam-infrastructure.md) | AWS SAM as the infrastructure tool | Accepted (2026-11-19) |
| [0006](0006-two-scoring-implementations-golden-vectors.md) | Two scoring implementations kept equal by golden vectors | Accepted (2026-11-19) |
| [0007](0007-gitflow-and-apache-license.md) | Gitflow and the Apache-2.0 license | Accepted (2026-11-19). The license may be revisited by a legal review |
| [0008](0008-layered-backend-not-hexagonal.md) | Simple layered backend instead of a hexagonal architecture | Accepted (2026-11-19) |
| [0009](0009-region-and-bedrock-nova-micro.md) | Region us-east-1 and Amazon Nova Micro for song resolution | Accepted (2026-12-06). Decision 1 (Region) superseded by 0013. Forced tool use on Nova Micro verified on 2026-12-07 (task 3.4) |
| [0010](0010-plans-quotas-and-vouchers.md) | Plans, daily quotas, the plan guard and vouchers | Accepted (2026-12-06) |
| [0011](0011-session-plausibility-checks.md) | Plausibility checks on a finished session | Accepted (2026-12-06). Accepted limit W5 |
| [0012](0012-lrclib-registration-snyk-and-iac-checks.md) | LRCLIB registration, no Snyk, and the offline checks of the template | Accepted (2026-12-06). Several facts not verified until spec 003 |
| [0013](0013-region-us-east-2-and-us-inference-profile.md) | Region us-east-2 and the United States inference profile | Accepted (2026-12-21). Model call through the profile not verified until the first deployment |
