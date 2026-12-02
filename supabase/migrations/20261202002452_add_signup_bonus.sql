/*
# New-player USDC signup bonus

1. Summary
   Every new player now starts their Metal Titans career with a one-time
   25 USDC signup bonus, credited to their wallet the moment their account is
   created. This lets them book a first studio session or buy starter gear
   before earning anything from gigs.

2. Modified Tables
   - `profiles` — new rows are created with `usdc_balance` 25 instead of 0
     (existing rows are untouched).

3. New Functions
   - None. `handle_new_user` is updated to also write a `signup_bonus` row to
     the `transactions` ledger, so the bonus is fully auditable like every
     other balance change.

4. Security
   - No policy or grant changes; the trigger runs as before.

5. Notes
   - Idempotent: replacing the trigger function is safe to re-run.
   - Existing players who already signed up keep their current balance.
*/

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, usdc_balance)
  VALUES (NEW.id, split_part(NEW.email, '@', 1), 25)
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.transactions (user_id, tx_type, amount_usdc, description)
  VALUES (NEW.id, 'signup_bonus', 25, 'Welcome bonus — welcome to Metal Titans');

  RETURN NEW;
END;
$$;
