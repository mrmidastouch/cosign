# Product analytics retention worker

The scheduled worker calls the existing `public.prune_product_analytics_events()`
RPC once daily. The RPC deletes first-party workspace analytics events older
than 30 days and returns a count; the worker discards that count and responds
with only `{ "ok": true }`. It never reads or returns event records.

## Staging configuration

- `COSIGN_BACKEND_ENV=staging`
- `COSIGN_PRODUCT_ANALYTICS_RETENTION_ENABLED=true`
- `COSIGN_ANALYTICS_RETENTION_WORKER_SECRET`: dedicated high-entropy secret of
  at least 32 characters, stored only in Supabase Edge Function secrets and the
  trusted GitHub Actions repository secret
- `SUPABASE_URL=https://uezrfdruqotvwzlzglqi.supabase.co`
- Supabase service-role/secret key configuration
- GitHub Actions secret `COSIGN_ANALYTICS_RETENTION_WORKER_SECRET`
- GitHub Actions variable
  `COSIGN_STAGING_PRODUCT_ANALYTICS_RETENTION_ENABLED=true`

The handler rejects browser-origin requests, requires the worker secret, and
fails closed unless it is enabled and pointed at the exact Staging Supabase
project. The workflow calls only that Staging project and is disabled by
default. No service-role key is stored in GitHub Actions. Production is not
supported by this worker.

## Local verification

Run `node --test supabase/functions/product-analytics-retention/tests/*.test.mjs`.
Tests use a mocked PostgREST response and verify authentication, environment
pinning, default-off behavior, and the exact RPC path. They do not contact a
hosted project or modify analytics data.

The source and local tests do not mean the Staging function has been deployed
or scheduled. Set the Staging secret and deployment/workflow gates only after
the function is deployed and the invocation is accepted in the non-production
project. Production collection remains subject to separate retention and
consent approval.
