/*
# Real USDC deposits and withdrawals

1. Summary
   Players can now connect a real Web3 wallet (MetaMask and other EVM
   wallets) and move REAL USDC in and out of the game:
   - DEPOSIT: the player sends USDC on a supported EVM chain to the game's
     treasury address shown in the app. The game detects it via the public
     RPC, verifies the transaction on-chain (recipient, token contract,
     amount, confirmation depth), and credits the player's in-game wallet.
     The game never accepts a deposit claim from the browser.
   - WITHDRAW: the player requests a payout to their connected address.
     Requests queue up, and an operator-run payout job (an edge function
     holding the treasury key) pays them out on-chain and marks them paid.

   A withdrawal NEVER credits or debits the in-game balance directly: the
   balance is debited atomically when the request is created (funds move to
   "pending withdrawal"), and a separate operator step finalizes or refunds
   it. A player can never cancel-and-keep or double-spend.

2. New Tables
   - `wallet_links` — one row per player: their connected EVM address and
     when it was linked. An address can belong to at most one player.
   - `deposits` — one row per on-chain deposit we detected: chain, tx hash
     (unique — replay protection), sender/recipient, amount, block number,
     status (confirmed → credited, or rejected), and which player got it.
   - `withdrawal_requests` — one row per payout request: chain, destination
     address, amount, status (pending → paid, or pending → refunded with a
     reason), tx hash once paid, and operator bookkeeping.

3. Modified Tables
   - `transactions` — two new ledger types: `usdc_deposit` (real money in)
     and `usdc_withdrawal` (real money out, debited when the request is
     queued).

4. Security
   - RLS enabled on all three new tables, owner-scoped to auth.uid().
   - Players can SELECT their own rows and INSERT nothing; deposits are
     created only by the verify-deposit edge function (service role), and
     withdrawals only through the request_withdrawal server function.
   - `request_withdrawal` (SECURITY DEFINER, caller = auth.uid()):
     validates the destination, enforces min/max and a withdrawable rule
     tied to the verified deposit total, debits the balance through the
     shared ledger, and queues the request. All amount math is server-side;
     nothing about the amount is accepted from the client.
   - Functions: search_path pinned; EXECUTE revoked from anon/PUBLIC.

5. Notes
   - Amounts use numeric(20,6) like the rest of the USDC code.
   - The withdrawable cap (real deposits − real withdrawals to date) is a
     deliberate anti-fraud limit: USDC earned from gigs and bonuses is not
     withdrawable until the player has deposited real USDC. Easy to relax
     later; very hard to claw back funds already sent.
   - Safe to re-run (idempotent column/table/policy creation).
*/

-- ----------------------------------------------------------------
-- ledger types for real USDC movement
-- ----------------------------------------------------------------
ALTER TABLE public.transactions DROP CONSTRAINT IF EXISTS transactions_tx_type_check;
ALTER TABLE public.transactions ADD CONSTRAINT transactions_tx_type_check
CHECK (tx_type IN ('signup_bonus', 'gig_payout', 'royalty', 'gear_purchase', 'studio_fee', 'usdc_deposit', 'usdc_withdrawal'));

-- ----------------------------------------------------------------
-- wallet links
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.wallet_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  address text NOT NULL,
  chain_id integer NOT NULL,
  linked_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id),
  UNIQUE (address)
);

ALTER TABLE public.wallet_links ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.wallet_links TO authenticated;
GRANT SELECT ON public.wallet_links TO service_role;

DROP POLICY IF EXISTS "wallet_links_select_own" ON public.wallet_links;
CREATE POLICY "wallet_links_select_own" ON public.wallet_links
FOR SELECT TO authenticated USING (auth.uid() = user_id);

-- ----------------------------------------------------------------
-- deposits (created only by the verify-deposit edge function)
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.deposits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  chain_id integer NOT NULL,
  tx_hash text NOT NULL,
  from_address text NOT NULL,
  to_address text NOT NULL,
  amount numeric(20,6) NOT NULL CHECK (amount > 0),
  block_number bigint NOT NULL,
  status text NOT NULL DEFAULT 'confirmed'
    CHECK (status IN ('confirmed', 'credited', 'rejected')),
  reject_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (chain_id, tx_hash)
);

CREATE INDEX IF NOT EXISTS deposits_user_idx ON public.deposits (user_id);

ALTER TABLE public.deposits ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.deposits TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.deposits TO service_role;

DROP POLICY IF EXISTS "deposits_select_own" ON public.deposits;
CREATE POLICY "deposits_select_own" ON public.deposits
FOR SELECT TO authenticated USING (auth.uid() = user_id);

-- ----------------------------------------------------------------
-- withdrawal requests (created only by request_withdrawal)
-- ----------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.withdrawal_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  chain_id integer NOT NULL,
  to_address text NOT NULL,
  amount numeric(20,6) NOT NULL CHECK (amount > 0),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'paid', 'refunded')),
  tx_hash text,
  reject_reason text,
  created_at timestamptz NOT NULL DEFAULT now(),
  paid_at timestamptz
);

CREATE INDEX IF NOT EXISTS withdrawal_requests_user_idx ON public.withdrawal_requests (user_id);
CREATE INDEX IF NOT EXISTS withdrawal_requests_pending_idx ON public.withdrawal_requests (status)
WHERE status = 'pending';

ALTER TABLE public.withdrawal_requests ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.withdrawal_requests TO authenticated;
GRANT SELECT, UPDATE ON public.withdrawal_requests TO service_role;

DROP POLICY IF EXISTS "withdrawal_requests_select_own" ON public.withdrawal_requests;
CREATE POLICY "withdrawal_requests_select_own" ON public.withdrawal_requests
FOR SELECT TO authenticated USING (auth.uid() = user_id);

-- ----------------------------------------------------------------
-- withdrawable balance: verified deposits in minus withdrawals out
-- ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.withdrawable_usdc(p_user uuid)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT SUM(amount) FROM public.deposits
    WHERE user_id = p_user AND status = 'credited'
  ), 0)
  - COALESCE((
    SELECT SUM(amount) FROM public.withdrawal_requests
    WHERE user_id = p_user AND status IN ('pending', 'paid')
  ), 0);
$$;

REVOKE EXECUTE ON FUNCTION public.withdrawable_usdc(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdrawable_usdc(uuid) TO authenticated;

-- ----------------------------------------------------------------
-- request a withdrawal (server-validated, debits immediately)
-- ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_withdrawal(p_chain_id integer, p_amount numeric)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_amount numeric(20,6);
  v_link record;
  v_withdrawable numeric(20,6);
  v_id uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sign in required';
  END IF;

  IF p_amount IS NULL THEN
    RAISE EXCEPTION 'Invalid amount';
  END IF;
  v_amount := ROUND(p_amount, 6);
  IF v_amount < 1 OR v_amount > 10000 THEN
    RAISE EXCEPTION 'Withdrawals must be between 1 and 10000 USDC';
  END IF;

  SELECT * INTO v_link FROM public.wallet_links WHERE user_id = v_user;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Connect a wallet first';
  END IF;

  v_withdrawable := public.withdrawable_usdc(v_user);
  IF v_withdrawable < v_amount THEN
    RAISE EXCEPTION 'Withdrawable amount exceeded (% USDC withdrawable)', v_withdrawable;
  END IF;

  PERFORM public.apply_ledger(v_user, 'usdc_withdrawal', -v_amount,
    format('Withdrawal request to %s', v_link.address));

  INSERT INTO public.withdrawal_requests (user_id, chain_id, to_address, amount)
  VALUES (v_user, p_chain_id, v_link.address, v_amount)
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.request_withdrawal(integer, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_withdrawal(integer, numeric) TO authenticated;
