# Contributing to Caliper APM

Thank you for contributing to **Caliper APM**! Before opening a PR, please review [`NORTH_STAR.md`](NORTH_STAR.md) and [`AGENTS.md`](AGENTS.md).

## Core Engineering Rules

1. **Strict Clean-Room Purity**: All code, schemas, UI components, and fixtures must be original open-source work. Never commit credentials, private domains, internal brand names, or personal paths. Run `./scripts/cleanroom-guard.sh` before committing.
2. **Native-First Separation**: `packages/sdk-android` and `packages/sdk-ios` MUST remain 100% free of React Native or JavaScript dependencies.
3. **Golden Contract Parity**: Any change to sampling (FNV-1a), 19-bucket histograms, zero-frame fluency classification, or sliding 24h quotas MUST update `packages/sdk-core/fixtures/contract-vectors.json` and pass across Go, Kotlin, Swift, and TypeScript.
4. **Zero-Lie Analytics & Real-Data Console**: Never zero-fill missing observations, never average daily P90 quantiles, and never add mock-only placeholder pages to `console/`.

## Check onboarding documentation

From the repository root, run the same checks as the README job in CI with [uv](https://docs.astral.sh/uv/).

```bash
uv run scripts/check-readme-links.py --self-test
uv run scripts/check-readme-links.py
uv run scripts/check-readme-facts.py --self-test
```

The link checker scans local Markdown, anchors and images. Add `--external` to list URLs for separate review. The facts check reads the English, Chinese, Japanese, Korean, Spanish and German READMEs and the Flutter guide. It checks the first example, SDK sources, iOS warnings, release status, replay and historical measurements. Its self-test also checks broken copies in memory.

When a verified release or translation changes these facts, update the affected pages and the corresponding expectations in [the checker](scripts/check-readme-facts.py) together. Verify public downloads before recommending a new version. The checks do not contact registries or assess translation quality.

## CI coverage

Every push to `main` and every pull request runs the clean-room guard and the README checks.
The [scope check](scripts/ci-scope.sh) skips the seven build and test jobs in `ci.yml` only
when the entire change consists of root Markdown, Markdown under `docs/`, PNGs under
`docs/assets/` or the two README checkers. Package documentation, workflow edits, mixed
changes and unavailable or empty diffs get the full suite. Docker E2E runs independently.

To run all checks in `ci.yml` on demand, choose **Actions → CI → Run workflow**.
The iOS job defaults to `macos-26` (Apple silicon). If no runner picks it up, select
`macos-15-intel` in a new manual run to execute the same tests on Intel.

## Local Verification Checklist

```bash
./scripts/cleanroom-guard.sh
(cd server && go vet ./... && go test -race ./...)
(cd console && npm test && npx tsc --noEmit && npm run build)
(cd packages/sdk-react-native && node --test tests/*.test.ts)
(cd packages/sdk-ios && swift test)
(cd packages/sdk-android && gradle :caliper-core:test)
(cd packages/gradle-plugin && gradle test)
ruby packages/fastlane-plugin/test/uploader_test.rb
./demo-app/chaos-lab/run-chaos-e2e.sh
```
