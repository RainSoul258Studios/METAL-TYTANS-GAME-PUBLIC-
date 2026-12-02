/*
# Time-based energy recovery

1. Summary
   Energy now recovers over time: every 30 seconds a player regains 1 energy,
   up to the cap of 100. This paces the gig loop — bigger venues cost more
   energy, and waiting (or coming back later) refills the tank. Recovery is
   calculated on the server so it cannot be faked by the browser.

2. Modified Tables
   - `profiles` — NEW `energy_updated_at` timestamp, set to the moment of
     signup; tracks when energy was last accounted for.

3. New Functions
   - `sync_energy()` — recomputes the caller's energy from elapsed time and
     saves it. Called automatically at the start of every gig, and callable
     by the app when it loads the profile. Returns the refreshed energy.

4. Modified Functions
   - `play_gig` — now syncs energy first, so a player returning after a
     break can immediately afford a venue they'd otherwise be too tired for.

5. Security
   - `sync_energy` is SECURITY DEFINER with a pinned search path; EXECUTE is
     revoked from anon/PUBLIC and granted to authenticated only.

6. Notes
   - Idempotent: safe to re-run. Existing players' `energy_updated_at` is
     backfilled to now(), so they start regaining energy immediately.
*/

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS energy_updated_at timestamptz NOT NULL DEFAULT now();

UPDATE public.profiles SET energy_updated_at = now() WHERE energy_updated_at IS NULL;

CREATE OR REPLACE FUNCTION public.sync_energy()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_energy integer;
  v_updated timestamptz;
  v_gained integer;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;

  SELECT energy, energy_updated_at INTO v_energy, v_updated
  FROM public.profiles WHERE id = v_user;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profile not found';
  END IF;

  v_gained := floor(extract(epoch FROM (now() - v_updated)) / 30)::int;

  IF v_gained > 0 AND v_energy < 100 THEN
    UPDATE public.profiles
    SET energy = LEAST(100, energy + v_gained),
        energy_updated_at = energy_updated_at + (v_gained * interval '30 seconds')
    WHERE id = v_user
    RETURNING energy INTO v_energy;
  END IF;

  RETURN v_energy;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_energy() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_energy() TO authenticated;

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

  PERFORM public.sync_energy();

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
  SET energy = energy - v_venue.energy_cost,
      energy_updated_at = now()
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
