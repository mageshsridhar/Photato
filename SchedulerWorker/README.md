# Photato Cloud Scheduler (Cloudflare Worker)

Runs on Cloudflare's free tier (no credit card required) and publishes scheduled Instagram Feed posts and 2–20 photo Carousels on time to the minute — even when your Mac, iPhone, and iPad are asleep or offline.

## 1-Time Free Setup (~2 minutes)

```bash
cd SchedulerWorker
npx wrangler login
npx wrangler kv namespace create SCHEDULES_KV
```

Copy `wrangler.toml.example` to `wrangler.toml` (git-ignored) and paste the KV `id` printed above.

Then set your private Worker secrets (stored encrypted on Cloudflare, never committed to git):

```bash
# Pick any long random API key (you'll paste this once in Photato Settings)
npx wrangler secret put PHOTATO_API_KEY

# Same Instagram & Backblaze B2 values you already use in Photato
npx wrangler secret put IG_ACCESS_TOKEN
npx wrangler secret put IG_USER_ID
npx wrangler secret put B2_KEY_ID
npx wrangler secret put B2_APP_KEY
npx wrangler secret put B2_BUCKET_NAME
```

Deploy:

```bash
npx wrangler deploy
```

Paste the printed `https://photato-scheduler.<your-subdomain>.workers.dev` URL and your `PHOTATO_API_KEY` into **Photato → Sync & Publishing → Instagram Publishing → Cloud Scheduler**.
