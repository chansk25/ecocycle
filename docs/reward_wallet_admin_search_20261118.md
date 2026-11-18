# Admin wallet search and paging — 18 November 2026

Applied to the linked ecoCycle Supabase project after separate owner approval.

The Rewards page keeps Voucher catalogue → Customer wallets → Reward rules.
Wallets show at most five customers, replacing the visible page when Previous
or Next is used. Search matches customer name or email across the full database
before paging, trims surrounding whitespace and ignores case. Percent and
underscore characters are literal text. An extra read-only lookahead row
determines whether Next is available; it is never displayed.

Search resets to page one and waits 300 ms after typing. Refresh preserves the
current query/page. Wallet requests run independently of rule loading, with
their own retry/error state. Search changes and account changes invalidate old
responses; signing out clears the search and wallet rows. Opening a customer's
wallet still opens their protected reward history.

`supabase/reward_wallet_admin_search_20261118.sql` adds only
`admin_search_reward_accounts(text,uuid,integer)`. It requires an active admin,
uses an empty search path, bounds inputs and preserves all original attributes.
It changes no records, columns, balances, rewards, existing functions or Edge
Functions. No customer emails or credentials are returned. Existing admin wallet
reads stay available for older clients. Installation does not create test users.

Tests cover full-list name/email matching, literal search strings, stable paging,
lookahead, permissions, unchanged balances/ledger/functions, invalid inputs,
empty results, retry, search races and sign-out. All database scenarios use a
disposable local PostgreSQL fixture; no live customer data is fabricated.

After the approved SQL is installed, use Admin → Rewards → Customer wallets.
Search for a known customer's name or email, clear search, page forwards/back,
and open a wallet to confirm its history. Fewer than six matching wallets
correctly leaves Next disabled.

Validation: 870 Flutter tests, 55 disposable PostgreSQL scenarios and the
four-layout production preview passed. Flutter analysis reported no issues.
The backend-enforced read-only preflight confirmed the linked ecoCycle project,
the five original wallet columns, existing profile name/email fields and that
the new function is not yet installed. No live test customer or wallet was made.

Reviewed SQL SHA256:
`3CF4674899E5A14A44E959590E91EB33A8B1D20632393833F6C4F1B4B8B03CBD`.

[Mobile wallet preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-wallet-search-2026-11-18/rewards-mobile-dark-wallets.png).

## Approved installation

Applied only the file above after rechecking its approved SHA256 and target
project. Read-only postchecks confirm the installed function body matches source,
the empty search path and security-definer setting, and execute grants limited
to the owner and authenticated callers (the body requires an active admin).
Before/after fingerprints match for the original read function, wallet columns,
all wallet rows and the reward ledger. No test account, reward or disposal was
created, no existing record was changed, and no Edge Function was deployed.

[Verification summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-wallet-search-2026-11-18/deployment/verification-summary.json).
