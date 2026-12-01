# Project memory

## Product intent & audience

- **Metal-Tytans-Game** ("Metal Titans") — a game project; genre and core loop not yet defined.
- No game code exists yet; only a title and an empty lockfile were present at first turn.
- Likely involves player progression, items, and inventory management.
- Audience assumed to be general game players; specific demographic unknown.

## Brand personality & voice

- Insufficient context to infer; project is pre-build.
- Tone in assistant output was plain/informative rather than themed.

## Visual design & UX direction

- No UI, screens, or styling exist yet; nothing inferred.
- Future screens may include game UI, shop, inventory, leaderboards (suggested, not confirmed).

## Decisions, constraints & rationale

- Database created first (before app code) to establish a data foundation.
- **Tables created:**
  - `players` — display name, level, XP, coins; one profile per player; created automatically on signup.
  - `item catalog` — shared/central list: name, short handle, description, rarity (common→legendary), stat numbers; read-only for players.
  - `inventory` — links players to items with quantity; prevents negative or duplicate per-item quantities.
- Row Level Security (RLS) applied so players can only view/edit their own data.
- Item catalog is centrally managed; players cannot edit it.
- Database skill/tooling used (Supabase-style RLS inferred from "safe rules" and per-player protection).

## Open questions & assumptions

- What kind of game is Metal Titans? (RPG, strategy, idle, battle?)
- What additional tables/features are needed next (battles, leaderboards, shops, save slots)?
- How should items affect gameplay/stats?
- Is there a preferred database platform (Supabase assumed)?
- No `.bolt/prompt` provided — global instructions unavailable for this project.