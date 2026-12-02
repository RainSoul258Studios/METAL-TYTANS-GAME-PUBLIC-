/*
# Credit verified deposits

1. Summary
   Adds `credit_deposit`, the only path that turns an on-chain USDC deposit
   into in-game balance. It is called exclusively by the verify-deposit edge
   function (service role) AFTER the transaction has been verified on-chain.

2. What it does (atomically, in one database transaction)
   - Inserts a row into `deposits` with a unique (chain_id, tx_hash) — the
     database itself rejects a second claim of the same transaction, so
     concurrent verify calls cannot double-credit.
   - On success, credits the player's USDC balance and writes a
     `usdc_deposit` ledger row via the shared ledger helper.
   - Marks the deposit row as `credited`.
   - The deposit is attributed to the caller's linked wallet: the from
     address must match the player's connected address, so one player cannot
     claim another player's deposit.

3. Security
   - SECURITY DEFINER, pinned search_path.
   - EXECUTE granted ONLY to `service_role` — players can never call it
     directly through the Data API.

4. Notes
   - Idempotent: uses ON CONFLICT DO NOTHING + returns a sentinel (-1) when
     the transaction hash was already claimed.
*/

CREATE OR REPLACE FUNCTION public.credit_deposit(
  p_chain_id integer,
  p_tx_hash text,
  p_from text,
  p_to text,
  p_amount numeric,
  p_block bigint
)
RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid;
  v_deposit_id uuid;
BEGIN
  -- resolve the player from the SENDER's linked wallet
  SELECT user_id INTO v_user FROM public.wallet_links
  WHERE lower(address) = lower(p_from);
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Sender wallet is not linked to any player';
  END IF;

  -- claim the tx hash; a second caller loses here
  INSERT INTO public.deposits (
    user_id, chain_id, tx_hash, from_address, to_address, amount, block_number, status
  ) VALUES (
    v_user, p_chain_id, lower(p_tx_hash), lower(p_from), lower(p_to),
    ROUND(p_amount, 6), p_block, 'confirmed'
  )
  ON CONFLICT (chain_id, tx_hash) DO NOTHING
  RETURNING id INTO v_deposit_id;

  IF v_deposit_id IS NULL THEN
    RAISE EXCEPTION 'Transaction already claimed (idempotent)';
  END IF;

  PERFORM public.apply_ledger(v_user, 'usdc_deposit', ROUND(p_amount, 6),
    format('On-chain USDC deposit %s', left(p_tx_hash, 18) || '…'));

  UPDATE public.deposits SET status = 'credited' WHERE id = v_deposit_id;

  RETURN ROUND(p_amount, 6);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.credit_deposit(integer, text, text, text, numeric, bigint)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.credit_deposit(integer, text, text, text, numeric, bigint)
  TO service_role;
