# Caliper APM Web Console (`console/`)

Clean-Room React 19 + TypeScript + Vite + Tailwind + shadcn/ui + ECharts console.
Rule from `NORTH_STAR.md`: Every page is backed 100% by real ingested server data—zero mock placeholder tabs.

v0.1 Pages:
1. Overview & Version Comparison
2. Stability (Crash / ANR / Abnormal Exit + Symbolicated Stack Drawer)
3. Experience & Fluency (3-Stage Cold Start, Frame Jank, Same-Window Stall Stack)
4. Resources & Network (CPU/Memory/LongTask + API Denominator + Transport Waterfall)
5. Releases, Symbols & Alerts

## Replay a performance investigation

Start the collector and seed traffic with `./scripts/dev-quickstart.sh` from the repository root.
Open the [scrolling example](http://127.0.0.1:8080/?tour=scroll&lang=en) and inspect the stack,
CPU samples and fixed release. The case picker also includes crash, Flutter, power and playback
investigations. The walkthrough only appears for the demo replay. The first-event setup stays separate.

Use the release check's **Share** button to preserve the baseline, candidate and canary window.
For a direct link, use `?tour=release&stage=early`, `?tour=release&stage=regression` or
`?tour=release&stage=fixed`. Add `&platform=ios` for the iOS replay.

The [Pages workflow](../.github/workflows/pages.yml) generates the static site from an isolated
collector. The static build reads `demo-index.json` and content-addressed files in `demo-data/`.
It also ships `demo-snapshot.json` for older clients. Deploy the files from the same build together.
Serve `.json.gz` as gzip files or with HTTP gzip encoding. The client decompresses each file once.
Keep `VITE_DEMO_MODE` off when building a console for your own collector.
