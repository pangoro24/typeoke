# Typeoke: architecture

Structure of the baseline. Behavior is in [functional.md](functional.md), tooling in [technical.md](technical.md).

## Scope of this document

The baseline deploys nothing. There is no cloud resource, no backend API, no database and no hosting: the game is a static web application that runs in a desktop browser and is built and tested in CI only. For that reason this document has no resource inventory and no cost table (cost: 0 USD). They arrive with the first deployment spec ("spec 003" in the project plan, which creates the dev environment), together with the component and layer diagrams.

## Browser-only architecture

```
 Browser (desktop)
 +-------------------------------------------------------------+
 |  Flutter web application (Dart)                             |
 |    ui/        screens: song list, game, results             |
 |    game/      session, typing buffer, clocks, breakdown     |
 |    scoring/   live scoring engine (integers, code points)   |
 |    fixtures/  loads and validates the bundled songs         |
 |    player/    the only code that talks to the YouTube API   |
 |  Bundled assets: two fixture songs, Roboto fonts            |
 +-------------------------------------------------------------+
        | iframe + IFrame Player API (script from youtube.com)
        v
   Official YouTube player (audio and video stay inside it)
```

- All game logic and scoring run in the browser; the fixtures are read from the application bundle and nothing is sent to any server of the project. Nothing is stored in the browser.
- The video is shown only through the official YouTube embedded player; the application reads the playhead time and player state from the documented API and never touches audio or video data ([ADR 0002](adr/0002-no-youtube-audio-or-video-handling.md), [ADR 0004](adr/0004-youtube-player-policy-compliance.md)).
- The scoring rules exist twice, a Python library that will be authoritative on the server and the Dart engine used live, kept equal by shared golden vectors ([ADR 0006](adr/0006-two-scoring-implementations-golden-vectors.md), [scoring.md](scoring.md)). In the baseline the Python library is built and tested but not deployed.
- The Python side is a simple layered design (logic modules with no cloud SDK, network or file input and output), not a hexagonal one ([ADR 0008](adr/0008-layered-backend-not-hexagonal.md)); handlers and integration modules arrive in the backend spec ("spec 002": API, sign-in, song resolution, persistence).

## Content security policy

Set as a `<meta>` tag in `src/frontend/web/index.html` and applied to the release build (`--csp --no-web-resources-cdn`):

| Directive | Value |
|---|---|
| `default-src` | `'none'` |
| `script-src` | `'self' 'wasm-unsafe-eval' https://www.youtube.com` |
| `frame-src` | `https://www.youtube.com https://www.youtube-nocookie.com` |
| `connect-src` | `'self' https://www.youtube.com` |
| `img-src` | `'self' data: blob: https://i.ytimg.com` |
| `style-src` | `'self' 'unsafe-inline'` |
| `font-src` | `'self' data:` |
| `worker-src` | `'self' blob:` |
| `manifest-src` | `'self'` |
| `object-src` | `'none'` |
| `base-uri` | `'self'` |
| `form-action` | `'none'` |

There is no `unsafe-eval` and no inline script. `wasm-unsafe-eval` is allowed because the engine may need it; whether it can be removed was not tested. `style-src 'unsafe-inline'` is present because the engine sets inline styles. All fonts are bundled, so no font origin is allowed. See [ADR 0001](adr/0001-frontend-stack-flutter-web.md), section "Content Security Policy".

## Branching and environments

The repository uses gitflow: short-lived branches are merged into `develop` by pull request. `develop` will deploy the `dev` environment from the first deployment spec; `main` is reserved for `prod` and deploys nothing yet. The CI runs on pull requests and pushes to both branches ([ADR 0007](adr/0007-gitflow-and-apache-license.md)).

## Decision records

| ADR | Title |
|---|---|
| [0001](adr/0001-frontend-stack-flutter-web.md) | Frontend stack, Flutter web |
| [0002](adr/0002-no-youtube-audio-or-video-handling.md) | No handling of YouTube audio or video |
| [0003](adr/0003-lrclib-only-lyrics-source.md) | LRCLIB as the only lyrics source |
| [0004](adr/0004-youtube-player-policy-compliance.md) | YouTube player policy compliance |
| [0005](adr/0005-aws-sam-infrastructure.md) | AWS SAM as the infrastructure tool |
| [0006](adr/0006-two-scoring-implementations-golden-vectors.md) | Two scoring implementations kept equal by golden vectors |
| [0007](adr/0007-gitflow-and-apache-license.md) | Gitflow and the Apache-2.0 license |
| [0008](adr/0008-layered-backend-not-hexagonal.md) | Simple layered backend instead of a hexagonal architecture |

ADRs 0003 and 0005 record choices for the backend and infrastructure that are implemented in later specs; nothing of them is built in the baseline.
