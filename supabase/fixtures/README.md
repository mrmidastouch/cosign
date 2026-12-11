# Local workflow fixtures

These fixtures create synthetic app-visible Creator and Brand records in a
fully migrated, disposable PostgreSQL database. They never connect to hosted
Supabase, and the runner rejects any URL that is not loopback or names a
Production/Staging project ref. The database name must include `test`,
`fixture`, or `disposable`.

Create a fresh local database and apply the migration/test chain through the
guarded runner. It checks the loopback URL, confirms the selected database is
empty, and then invokes the repository's migration harness:

```sh
createdb empty_cosign_test
COSIGN_TEST_DATABASE_URL='postgresql://postgres:postgres@127.0.0.1:54322/empty_cosign_test' \
  bash supabase/fixtures/workflows.sh migrate
```

Then seed three synthetic Creators, one Brand, one published UGC brief, two
Brand-side applicant records, a Creator application slot, fake social-account
metadata, Brand/Creator in-app notifications, and one accepted deal with an
**unsent draft** terms record:

```sh
COSIGN_TEST_DATABASE_URL='postgresql://postgres:postgres@127.0.0.1:54322/empty_cosign_test' \
COSIGN_FIXTURE_PASSWORD='choose a local-only password of 12+ characters' \
  bash supabase/fixtures/workflows.sh seed
```

On a local Supabase Auth schema, sign in with email/password using the
`COSIGN_FIXTURE_PASSWORD` value:

| Role | Email |
| --- | --- |
| Creator with accepted draft deal | `creator.one@cosign-fixture.test` |
| Creator with submitted application | `creator.two@cosign-fixture.test` |
| Creator ready to submit a fresh application | `creator.three@cosign-fixture.test` |
| Brand owner | `brand@cosign-fixture.test` |

The `migrate` action uses the repository's plain-PostgreSQL test harness; its
Auth stub has UUIDs only, so those rows are not sign-in accounts. For app
sign-in, start the local Supabase stack, apply the project migrations with
`supabase db reset`, then run `seed` against that local stack's database URL.
The fixture social handles, provider IDs, email addresses, profiles, and
campaign content are synthetic; the `example.test` and
`cosign-fixture.test` domains do not route mail. Provider account IDs are fake
metadata only, with no OAuth tokens, external account calls, or provider
metrics.

The accepted deal remains `contract_pending`, with a `draft_generated` contract
only. No legal policy or signature is fabricated; the fixture cannot start
work or trigger payment. Stripe, provider funding, and contract signing remain
disabled unless separately configured through the approved policy/provider
paths.

Reset the fixture rows after local UI work:

```sh
COSIGN_TEST_DATABASE_URL='postgresql://postgres:postgres@127.0.0.1:54322/empty_cosign_test' \
  bash supabase/fixtures/workflows.sh reset
```

Reset removes only rows connected to reserved fixture UUIDs. It refuses to
erase Credits/login streak, signature, payment, or outreach history. If a local
test creates any of those append-only/cyclic records, drop and recreate the
disposable database, rerun the migration chain, and seed again.

Check the URL safety gate without connecting to a database:

```sh
bash supabase/fixtures/workflows.sh guard-check
```
