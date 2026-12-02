# Project memory

## Product intent & audience

- **Metal-Tytans-Game** ("Metal Titans") — a music tycoon game modeled after "Rock God Tycoon" gameplay loop.
- Core loop: record songs in studio → play gigs at venues → earn USDC → buy better gear → unlock bigger venues.
- New players receive a one-time 25.00 USDC welcome bonus on signup.
- Audience: general game players interested in tycoon/progression games.

## Brand personality & voice

- Insufficient explicit context; tone remains plain/informative in assistant output.

## Visual design & UX direction

- App shell with tabbed navigation: Studio, Gigs, Gear Shop, Wallet.
- Auth screen as entry point; signup creates player profile automatically.
- USDC displayed dollar-style with 6-decimal stablecoin formatting.
- Wallet tab shows full ledger (payouts, royalties, purchases, studio fees) and recent gigs.
- Gear shop lists 11 items across guitars, amps, drums, effects, merch.
- Six venues tiered from Garage Corner to Titan Coliseum (1,000 USDC payout).
- Energy system paces gameplay (regenerates 1 point / 30 sec server-side).

## Decisions, constraints & rationale

- **Currency is in-game USDC only** — formatted like real USDC but no blockchain or real money involved. Real crypto deposits/withdrawals would need separate wallet integration.
- **Database-first approach** — all data foundations built before app code.
- **Tech stack:** Vite + Supabase; PL/pgSQL server functions for game logic.
- **Anti-cheat architecture:** wallet balance lives in database; browser never mutates it directly. Every payout, purchase, and fee calculated/validated server-side and recorded in a tamper-proof ledger.
- **Database tables (extended):**
  - `players` — display name, level, XP, USDC wallet balance, energy; auto-created on signup.
  - `item_catalog` / gear shop — read-only; 11 items; owned gear permanently raises song quality.
  - `inventory` — links players to gear with quantity; RLS-protected.
  - `songs` — recorded tracks with quality score based on gear + luck.
  - `venues` — six tiers with energy/level requirements and USDC payouts.
  - `performances` — gig history linking players, songs, venues, earnings.
  - `wallet_ledger` — append-only transaction log for all USDC movements.
- **Server functions:** `sync_energy` (time-based recovery on load), plus functions for studio recording, gig performances, gear purchases, and welcome bonus — all server-validated.
- Row Level Security (RLS) ensures players only access their own data.

## Open questions & assumptions

- Real USDC wallet integration (deposit/withdraw) is a potential follow-up if requested.
- Leaderboards, save slots, and social features not yet implemented.
- Song quality formula and venue payout balancing are initial values; may need tuning.
- No `.bolt/prompt` provided — global instructions unavailable for this project.