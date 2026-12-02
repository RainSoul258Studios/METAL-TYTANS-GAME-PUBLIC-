/*
# Finalize withdrawal payouts

1. Summary
   Adds `finalize_withdrawal`, used only by the operator payout job
   (process-withdrawals edge function, service role). It closes out a
   withdrawal request after the on-chain attempt:
   - PAID: records the on-chain transaction hash and marks the request paid.
     The in-game debit made at request time stays — the player received the
     real USDC.
   - REFUNDED: marks the request refunded with a reason and credits the
     in-game balance back via the shared ledger, so a failed payout never
     loses the player's funds.

2. Security
   - SECURITY DEFINER, pinned search_path.
   - EXECUTE granted ONLY to `service_role`; players can never call it.
   - Each request can be finalized exactly once: rows already `paid` or
     `refunded` are never re-processed (guarded UPDATE ... WHERE status =
     'pending').

3. Notes
   - Idempotent: re-running the payout job over the same pending set cannot
     double-refund or overwrite a recorded tx hash.
*/

CREATE OR REPLACE FUNCTION public.finalize_withdrawal(
  p_request_id uuid,
  p_paid boolean,
  p_tx_hash text,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_user uuid;
  v_amount numeric(20,6);
  v_status text;
BEGIN
  SELECT user_id, amount, status INTO v_user, v_amount, v_status
  FROM public.withdrawal_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_status IS DISTINCT FROM 'pending' THEN
    RETURN; -- already finalized
  END IF;

  IF p_paid THEN
    UPDATE public.withdrawal_requests
    SET status = 'paid', tx_hash = lower(p_tx_hash), paid_at = now()
    WHERE id = p_request_id AND status = 'pending';
  ELSE
    UPDATE public.withdrawal_requests
    SET status = 'refunded', reject_reason = left(coalesce(p_reason, 'payout failed'), 200)
    WHERE id = p_request_id AND status = 'pending';

    PERFORM public.apply_ledger(v_user, 'usdc_deposit', v_amount,
      'Refund of failed withdrawal request');
  END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.finalize_withdrawal(uuid, boolean, text, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_withdrawal(uuid, boolean, text, text)
  TO service_role;
