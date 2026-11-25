# SentinelNode (DeadMan)

Out-of-band server monitor and automated post-mortem diagnostic suite built for self-hosted Ubuntu servers (such as Dell Inspiron 14-3467 without a battery), backed by Cloudflare Workers + D1 and an offline-first Dark Bento Glassmorphism Flutter Android client.

## Architecture

```text
Ubuntu Server Agent (Go) ──HTTPS POST (15s)──▶ Cloud Watchdog (Cloudflare Workers + D1)
                                                        │
                                     FCM Push & REST    ▼
                                          Android Client (Flutter + SQLite + Riverpod)
```

## Monorepo Layout

- [`docs/prd_sentinelnode.md`](docs/prd_sentinelnode.md) — Product Requirements Document v2.0
- `agent/` — Lightweight Go telemetry heartbeat daemon & boot post-mortem analyzer (`systemd`)
- `cloud/` — Cloudflare Workers Dead-Man's Switch cron, D1 schema, REST API & FCM relay
- `app/` — Offline-first Flutter Android client with Dark Bento Grid Glassmorphism UI

## Quick Commands

### 1. Server Agent (`agent/`)
```bash
cd agent
go test -v ./...
GOOS=linux GOARCH=amd64 go build -o sentinel-agent .
```

### 2. Cloud Watchdog (`cloud/`)
```bash
cd cloud
npm test
npx wrangler d1 execute sentinel-db --file=./migrations/0001_init.sql
npx wrangler deploy
```

### 3. Android App (`app/`)
```bash
cd app
flutter pub get
flutter analyze
flutter test
```
