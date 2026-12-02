/*
# Metal Titans — tycoon game loop with USDC-style currency

1. Summary
   Extends the game with a tycoon-style loop inspired by music-tycoon games:
   players play gigs at venues, write songs in the studio, buy gear, and earn
   in-game currency. The in-game currency is denominated in USDC (a USD-backed
   stablecoin): the wallet balance is stored with 6 decimal places, exactly
   like USDC on-chain, and every balance change is recorded in a transaction
   ledger so the full flow of funds can be audited.

   IMPORTANT: this is in-game currency only. Balances are game numbers stored
   in this database. Nothing here touches a real blockchain, and nothing here
   moves real money or tokens.

2. New Tables
   - `venues` — where players play gigs. One row per venue with a name, a
     tier (basement → stadium), a payout in USDC, an energy cost, a minimum
     level, and a short flavor line. Read-only for players.
   - `gear` — the shop catalog. One row per item with a name, a slot
     (guitar, amp, drums, fx, merch), a price in USDC, a stat boost number,
     and a rarity. Read-only for players.
   - `player_gear` — gear a player bought, with the exact USDC price paid.
   - `songs` — songs a player wrote in the studio, with a title, a quality
     score (0-100), and a royalty income counter in USDC.
   - `performances` — one row per completed gig: which venue, which song,
     the USDC payout, the XP earned, and a quality score snapshot.
   - `transactions` — the USDC ledger. One row per balance change with a
     type (gig_payout, royalty, gear_purchase, studio_fee), a signed USDC
     amount (positive = in, negative = out), and a readable description.

3. Modified Tables
   - `profiles`
     - NEW `usdc_balance` numeric(20,6), default 0, never negative. This is
       the authoritative wallet. Players CANNOT edit it directly — it only
       changes through the server-side game functions (play_gig, write_song,
       collect_royalties, buy_gear), which validate every amount and record a
       ledger row in the same transaction.
     - NEW `energy` integer, default 100, capped at 100. Gigs cost energy;
       playing one is blocked server-side when there is not enough.
     - Client write access narrowed: players may change only their display
       name. Level, XP, coins (legacy), balance and energy are all
       function-managed.

4. New Functions (all SECURITY DEFINER, caller identified by auth.uid())
   - `play_gig(p_venue_id, p_song_id)` — checks energy and level gates,
     computes payout = venue payout * song quality factor, awards USDC + XP,
     spends energy, logs the performance and the ledger row. Returns the new
     balance and payout.
   - `write_song(p_title)` — validates the title (1-80 chars), costs 5 USDC
     of studio time, rolls a quality score weighted by the player's total
     gear stats, logs the ledger row. Returns the song row.
   - `collect_royalties()` — pays out accumulated song royalties to the
     wallet, resets the counters, logs the ledger row. Returns the new
     balance.
   - `buy_gear(p_gear_id)` — checks the balance server-side, deducts the
     catalog price, inserts the owned gear, logs the ledger row. Returns the
     new balance.

5. Security
   - RLS enabled on all new tables.
   - `venues` and `gear`: SELECT for authenticated players only; no client
     writes ever.
   - `player_gear`, `songs`, `performances`, `transactions`: full owner-scoped
     rules, ownership derived from the session, never from client input.
   - `transactions`: read-only for players — the ledger is append-only and
     only the game functions write to it.
   - Client INSERT/UPDATE on `profiles` narrowed to `display_name` only.
     The game functions use SECURITY DEFINER to write the protected columns.
   - All functions: search_path pinned, EXECUTE revoked from anon/PUBLIC and
     granted to authenticated only.
   - All statements idempotent-safe (drop-if-exists before create).

6. Notes
   - USDC-style amounts use numeric(20,6) (6 decimals) and round to 6 dp on
     every write so ledger totals always match balances.
   - The legacy integer `coins` column is left in place (untouched) so no
     data is lost; new code uses `usdc_balance` only.
*/

-- ----------------------------------------------------------------
-- protected columns on profiles
-- ----------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'usdc_balance'
  ) THEN
    ALTER TABLE public.profiles
      ADD COLUMN usdc_balance numeric(20,6) NOT NULL DEFAULT 0
      CHECK (usdc_balance >= 0);
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'energy'
  ) THEN
    ALTER TABLE public.profiles
      ADD COLUMN energy integer NOT NULL DEFAULT 100
      CHECK (energy BETWEEN 0 AND 100);
  END IF;
END $$;

-- players may only rename themselves; balance/energy/level/xp are
-- function-managed from now on
REVOKE INSERT, UPDATE ON public.profiles FROM authenticated;
GRANT INSERT (id, display_name) ON public.profiles TO authenticated;
GRANT UPDATE (display_name) ON public.profiles TO authenticated;

-- ----------------------------------------------------------------
-- shared catalogs (read-only for players)
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.venues (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name text NOT NULL,
  tier text NOT NULL CHECK (tier IN ('basement', 'club', 'theater', 'arena', 'stadium')),
  payout_usdc numeric(20,6) NOT NULL CHECK (payout_usdc >= 0),
  energy_cost integer NOT NULL DEFAULT 10 CHECK (energy_cost BETWEEN 0 AND 100),
  min_level integer NOT NULL DEFAULT 1 CHECK (min_level >= 1),
  flavor text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.gear (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name text NOT NULL,
  slot text NOT NULL CHECK (slot IN ('guitar', 'amp', 'drums', 'fx', 'merch')),
  price_usdc numeric(20,6) NOT NULL CHECK (price_usdc >= 0),
  stat_boost integer NOT NULL DEFAULT 0 CHECK (stat_boost >= 0),
  rarity text NOT NULL DEFAULT 'common'
    CHECK (rarity IN ('common', 'rare', 'epic', 'legendary')),
  description text,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.venues ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gear ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.venues TO authenticated;
GRANT SELECT ON public.gear TO authenticated;

DROP POLICY IF EXISTS "venues_select_authenticated" ON public.venues;
CREATE POLICY "venues_select_authenticated" ON public.venues
FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "gear_select_authenticated" ON public.gear;
CREATE POLICY "gear_select_authenticated" ON public.gear
FOR SELECT TO authenticated USING (true);

-- ----------------------------------------------------------------
-- player-owned game tables
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.player_gear (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  gear_id uuid NOT NULL REFERENCES public.gear(id) ON DELETE CASCADE,
  price_paid_usdc numeric(20,6) NOT NULL DEFAULT 0 CHECK (price_paid_usdc >= 0),
  acquired_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, gear_id)
);

CREATE TABLE IF NOT EXISTS public.songs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 80),
  quality integer NOT NULL DEFAULT 0 CHECK (quality BETWEEN 0 AND 100),
  royalty_pending_usdc numeric(20,6) NOT NULL DEFAULT 0 CHECK (royalty_pending_usdc >= 0),
  royalty_earned_usdc numeric(20,6) NOT NULL DEFAULT 0 CHECK (royalty_earned_usdc >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.performances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  venue_id uuid NOT NULL REFERENCES public.venues(id) ON DELETE CASCADE,
  song_id uuid REFERENCES public.songs(id) ON DELETE SET NULL,
  payout_usdc numeric(20,6) NOT NULL CHECK (payout_usdc >= 0),
  xp integer NOT NULL DEFAULT 0 CHECK (xp >= 0),
  quality integer NOT NULL DEFAULT 0 CHECK (quality BETWEEN 0 AND 100),
  played_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  tx_type text NOT NULL CHECK (tx_type IN ('signup_bonus', 'gig_payout', 'royalty', 'gear_purchase', 'studio_fee')),
  amount_usdc numeric(20,6) NOT NULL CHECK (amount_usdc <> 0),
  description text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS player_gear_user_idx ON public.player_gear (user_id);
CREATE INDEX IF NOT EXISTS songs_user_idx ON public.songs (user_id);
CREATE INDEX IF NOT EXISTS performances_user_idx ON public.performances (user_id);
CREATE INDEX IF NOT EXISTS transactions_user_idx ON public.transactions (user_id);

ALTER TABLE public.player_gear ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.songs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.performances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;

GRANT SELECT, DELETE ON public.player_gear TO authenticated;
GRANT SELECT ON public.songs TO authenticated;
GRANT SELECT ON public.performances TO authenticated;
GRANT SELECT ON public.transactions TO authenticated;

DROP POLICY IF EXISTS "player_gear_select_own" ON public.player_gear;
CREATE POLICY "player_gear_select_own" ON public.player_gear
FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "player_gear_delete_own" ON public.player_gear;
CREATE POLICY "player_gear_delete_own" ON public.player_gear
FOR DELETE TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "songs_select_own" ON public.songs;
CREATE POLICY "songs_select_own" ON public.songs
FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "performances_select_own" ON public.performances;
CREATE POLICY "performances_select_own" ON public.performances
FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "transactions_select_own" ON public.transactions;
CREATE POLICY "transactions_select_own" ON public.transactions
FOR SELECT TO authenticated USING (auth.uid() = user_id);

-- ----------------------------------------------------------------
-- ledger helper: one balance change + one ledger row, atomically
-- ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.apply_ledger(
  p_user uuid,
  p_type text,
  p_amount numeric,
  p_description text
) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_new_balance numeric(20,6);
BEGIN
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Invalid amount';
  END IF;

  UPDATE public.profiles
  SET usdc_balance = ROUND(usdc_balance + p_amount, 6)
  WHERE id = p_user
  RETURNING usdc_balance INTO v_new_balance;

  IF v_new_balance IS NULL THEN
    RAISE EXCEPTION 'Profile not found';
  END IF;
  IF v_new_balance < 0 THEN
    RAISE EXCEPTION 'Insufficient USDC balance';
  END IF;

  INSERT INTO public.transactions (user_id, tx_type, amount_usdc, description)
  VALUES (p_user, p_type, ROUND(p_amount, 6), p_description);

  RETURN v_new_balance;
END;
$$;

-- ----------------------------------------------------------------
-- game actions
-- ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.play_gig(p_venue_id uuid, p_song_id uuid)
RETURNS TABLE (payout_usdc numeric, xp integer, balance_usdc numeric, energy integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_venue public.venues%ROWTYPE;
  v_quality integer;
  v_payout numeric(20,6);
  v_xp integer;
  v_balance numeric(20,6);
  v_energy integer;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;

  SELECT * INTO v_venue FROM public.venues WHERE id = p_venue_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venue not found';
  END IF;

  SELECT energy, level INTO v_energy, v_xp FROM public.profiles WHERE id = v_user;
  IF v_energy < v_venue.energy_cost THEN
    RAISE EXCEPTION 'Not enough energy for this venue';
  END IF;
  IF v_xp < v_venue.min_level THEN
    RAISE EXCEPTION 'Level up to play this venue';
  END IF;

  SELECT quality INTO v_quality
  FROM public.songs
  WHERE id = p_song_id AND user_id = v_user;
  IF NOT FOUND THEN
    v_quality := 50;
  END IF;

  v_payout := ROUND(
    v_venue.payout_usdc * (0.7 + (v_quality::numeric / 100) * 0.6), 6);
  v_xp := 10 + (v_quality / 10);

  UPDATE public.profiles
  SET energy = energy - v_venue.energy_cost
  WHERE id = v_user
  RETURNING energy INTO v_energy;

  v_balance := public.apply_ledger(v_user, 'gig_payout', v_payout,
    format('Gig at %s (quality %s%%)', v_venue.name, v_quality));

  INSERT INTO public.performances (user_id, venue_id, song_id, payout_usdc, xp, quality)
  VALUES (v_user, p_venue_id, p_song_id, v_payout, v_xp, v_quality);

  UPDATE public.profiles
  SET xp = xp + v_xp
  WHERE id = v_user;

  RETURN QUERY SELECT v_payout, v_xp, v_balance, v_energy;
END;
$$;

CREATE OR REPLACE FUNCTION public.write_song(p_title text)
RETURNS public.songs
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_title text := trim(coalesce(p_title, ''));
  v_gear_boost integer;
  v_quality integer;
  v_song public.songs%ROWTYPE;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;
  IF v_title = '' OR char_length(v_title) > 80 THEN
    RAISE EXCEPTION 'Song title must be 1-80 characters';
  END IF;

  SELECT COALESCE(SUM(g.stat_boost), 0) INTO v_gear_boost
  FROM public.player_gear pg
  JOIN public.gear g ON g.id = pg.gear_id
  WHERE pg.user_id = v_user;

  v_quality := LEAST(100, GREATEST(5,
    30 + (v_gear_boost * 2) + floor(random() * 25)::int));

  PERFORM public.apply_ledger(v_user, 'studio_fee', -5,
    format('Studio session: %s', v_title));

  INSERT INTO public.songs (user_id, title, quality, royalty_pending_usdc)
  VALUES (v_user, v_title, v_quality, ROUND(v_quality * 0.10, 6))
  RETURNING * INTO v_song;

  RETURN v_song;
END;
$$;

CREATE OR REPLACE FUNCTION public.collect_royalties()
RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_total numeric(20,6);
  v_balance numeric(20,6);
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;

  SELECT COALESCE(SUM(royalty_pending_usdc), 0) INTO v_total
  FROM public.songs WHERE user_id = v_user;

  IF v_total <= 0 THEN
    RAISE EXCEPTION 'No royalties waiting to be collected';
  END IF;

  v_balance := public.apply_ledger(v_user, 'royalty', v_total,
    'Royalty collection from songs');

  UPDATE public.songs
  SET royalty_earned_usdc = royalty_earned_usdc + royalty_pending_usdc,
      royalty_pending_usdc = 0
  WHERE user_id = v_user;

  RETURN v_balance;
END;
$$;

CREATE OR REPLACE FUNCTION public.buy_gear(p_gear_id uuid)
RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_gear public.gear%ROWTYPE;
  v_balance numeric(20,6);
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;

  SELECT * INTO v_gear FROM public.gear WHERE id = p_gear_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Gear not found';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.player_gear
    WHERE user_id = v_user AND gear_id = p_gear_id
  ) THEN
    RAISE EXCEPTION 'You already own this gear';
  END IF;

  v_balance := public.apply_ledger(v_user, 'gear_purchase', -v_gear.price_usdc,
    format('Bought gear: %s', v_gear.name));

  INSERT INTO public.player_gear (user_id, gear_id, price_paid_usdc)
  VALUES (v_user, p_gear_id, v_gear.price_usdc);

  RETURN v_balance;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.apply_ledger(uuid, text, numeric, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.play_gig(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.write_song(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.collect_royalties() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.buy_gear(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.play_gig(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.write_song(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.collect_royalties() TO authenticated;
GRANT EXECUTE ON FUNCTION public.buy_gear(uuid) TO authenticated;

-- ----------------------------------------------------------------
-- seed catalogs (stable slugs, idempotent)
-- ----------------------------------------------------------------
INSERT INTO public.venues (slug, name, tier, payout_usdc, energy_cost, min_level, flavor) VALUES
  ('garage-corner', 'Garage Corner', 'basement', 12.5, 10, 1, 'Sticky floors, honest crowds.'),
  ('rusty-mic', 'The Rusty Mic', 'basement', 25, 15, 2, 'Open mic night, mostly.'),
  ('iron-horse-club', 'Iron Horse Club', 'club', 60, 25, 4, 'Where metal cut its teeth.'),
  ('molten-stage', 'The Molten Stage', 'theater', 150, 35, 6, 'Screaming fans, melting faces.'),
  ('thunder-dome', 'Thunder Dome', 'arena', 400, 50, 8, 'Sold out in four minutes.'),
  ('titan-coliseum', 'Titan Coliseum', 'stadium', 1000, 70, 10, 'The biggest stage on earth.')
ON CONFLICT (slug) DO NOTHING;

INSERT INTO public.gear (slug, name, slot, price_usdc, stat_boost, rarity, description) VALUES
  ('beater-strat', 'Beater Strat', 'guitar', 15, 1, 'common', 'It plays. Mostly in tune.'),
  ('chrome-ripper', 'Chrome Ripper', 'guitar', 80, 3, 'rare', 'Cut through any wall of sound.'),
  ('netheraxe', 'Netheraxe', 'guitar', 300, 6, 'epic', 'Forged in backstage fires.'),
  ('busker-amp', 'Busker Amp', 'amp', 20, 1, 'common', 'Loud enough to matter.'),
  ('stack-of-doom', 'Stack of Doom', 'amp', 180, 5, 'epic', 'Neighbors have filed complaints.'),
  ('practice-kit', 'Practice Kit', 'drums', 25, 1, 'common', 'Four drums and the truth.'),
  ('double-kick-beast', 'Double-Kick Beast', 'drums', 220, 5, 'epic', 'Blast beats on demand.'),
  ('distortion-pedal', 'Distortion Pedal', 'fx', 30, 2, 'common', 'One knob: more.'),
  ('hell-chorus', 'Hell Chorus Rig', 'fx', 140, 4, 'rare', 'Angels weep, horns rise.'),
  ('tour-tee-bundle', 'Tour Tee Bundle', 'merch', 40, 2, 'common', 'Merch table essentials.'),
  ('gold-record-bundle', 'Gold Record Bundle', 'merch', 260, 5, 'legendary', 'For the platinum engineers.')
ON CONFLICT (slug) DO NOTHING;
