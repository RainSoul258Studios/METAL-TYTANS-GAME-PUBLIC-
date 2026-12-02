import { useEffect, useState } from "react";
import { formatUsdc } from "../../lib/format";
import type { Profile, Transaction, Performance } from "../../lib/types";
import { WalletConnect } from "./WalletConnect";
import { CryptoHistory } from "./CryptoHistory";
import type { ChainInfo } from "./WalletConnect";

interface Props {
  profile: Profile | null;
  transactions: Transaction[];
  performances: Performance[];
  sessionToken: string;
  chains: ChainInfo[];
  deposits: { id: string; chain_id: number; amount: number; status: string; created_at: string }[];
  withdrawals: { id: string; chain_id: number; to_address: string; amount: number; status: string; created_at: string }[];
  linkedAddress: string | null;
  linkedChainId: number | null;
  withdrawable: number;
  onWalletLinked: (address: string, chainId: number) => void;
  onRequestWithdrawal: (amount: number) => void;
  onNotice: (kind: "good" | "bad", msg: string) => void;
  busy: boolean;
}

const TX_LABELS: Record<Transaction["tx_type"], string> = {
  signup_bonus: "Signup bonus",
  gig_payout: "Gig payout",
  royalty: "Royalties",
  gear_purchase: "Gear purchase",
  studio_fee: "Studio session",
  usdc_deposit: "USDC deposit",
  usdc_withdrawal: "USDC withdrawal",
};

export function WalletTab({
  profile,
  transactions,
  performances,
  sessionToken,
  chains,
  deposits,
  withdrawals,
  linkedAddress,
  linkedChainId,
  withdrawable,
  onWalletLinked,
  onRequestWithdrawal,
  onNotice,
  busy,
}: Props) {
  if (!profile) return <p className="empty">Loading your wallet…</p>;

  const [depositOpen, setDepositOpen] = useState(false);
  const [withdrawOpen, setWithdrawOpen] = useState(false);
  const [withdrawAmount, setWithdrawAmount] = useState("");

  const chainName = (id: number) => chains.find((c) => c.chainId === id)?.name ?? `chain ${id}`;

  return (
    <div>
      <div className="wallet-summary">
        <div className="wallet-balance">
          <span className="stat-label">In-game balance</span>
          <span className="wallet-amount">{formatUsdc(profile.usdc_balance)} USDC</span>
        </div>
        <div className="wallet-side">
          <div>
            <span className="stat-label">Withdrawable (deposited funds)</span>
            <span className="wallet-sub">{formatUsdc(withdrawable)} USDC</span>
          </div>
          <div>
            <span className="stat-label">Level / XP</span>
            <span className="wallet-sub">{profile.level} / {profile.xp}</span>
          </div>
        </div>
      </div>

      <div className="crypto-actions">
        <button className="btn btn-primary" onClick={() => setDepositOpen(!depositOpen)}>
          Deposit real USDC
        </button>
        <button
          className="btn btn-secondary"
          onClick={() => setWithdrawOpen(!withdrawOpen)}
          disabled={!linkedAddress || withdrawable < 1}
        >
          Withdraw
        </button>
      </div>

      <WalletConnect
        sessionToken={sessionToken}
        linkedAddress={linkedAddress}
        linkedChainId={linkedChainId}
        onLinked={onWalletLinked}
        onError={(msg) => onNotice("bad", msg)}
      />

      {depositOpen && (
        <div className="crypto-panel">
          <h3>Deposit USDC</h3>
          {!linkedAddress ? (
            <p className="hint">Connect your Web3 wallet first — deposits are credited to its owner.</p>
          ) : chains.length === 0 ? (
            <p className="hint">Deposits are not configured yet. Check back soon.</p>
          ) : (
            chains.map((c) => (
              <div key={c.chainId} className="deposit-row">
                <div>
                  <strong>{c.name}</strong>
                  <div className="tx-detail">
                    Send USDC on this chain to the game treasury, then paste your
                    transaction hash below. Minimum 1.00 USDC · {c.confirmations} confirmations required.
                  </div>
                </div>
                <DepositForm chainId={c.chainId} sessionToken={sessionToken} onNotice={onNotice} />
              </div>
            ))
          )}
          <p className="hint">
            Only send USDC. Deposits are credited after on-chain verification — the
            game checks the blockchain itself and never trusts a claim.
          </p>
        </div>
      )}

      {withdrawOpen && (
        <div className="crypto-panel">
          <h3>Withdraw USDC</h3>
          {linkedAddress ? (
            <>
              <p className="hint">
                Payout goes to your connected wallet ({chainName(linkedChainId ?? 0)}).
                Minimum 1.00 USDC. Only deposited (verified) funds are withdrawable —
                in-game winnings stay in the game.
              </p>
              <div className="studio-form">
                <label className="field">
                  <span>Amount (max {formatUsdc(withdrawable)} USDC)</span>
                  <input
                    type="number"
                    min="1"
                    step="0.01"
                    value={withdrawAmount}
                    onChange={(e) => setWithdrawAmount(e.target.value)}
                    placeholder="1.00"
                  />
                </label>
                <button
                  className="btn btn-primary"
                  disabled={busy || !withdrawAmount || Number(withdrawAmount) < 1}
                  onClick={() => {
                    onRequestWithdrawal(Number(withdrawAmount));
                    setWithdrawAmount("");
                  }}
                >
                  Request withdrawal
                </button>
              </div>
            </>
          ) : (
            <p className="hint">Connect a Web3 wallet to withdraw.</p>
          )}
        </div>
      )}

      <CryptoHistory deposits={deposits} withdrawals={withdrawals} chainName={chainName} />

      <h2 className="section-title">In-game USDC ledger</h2>
      {transactions.length === 0 ? (
        <p className="empty">No transactions yet.</p>
      ) : (
        <div className="tx-list">
          {transactions.map((t) => {
            const amount = Number(t.amount_usdc);
            return (
              <div key={t.id} className="tx-row">
                <div>
                  <span className="tx-desc">{TX_LABELS[t.tx_type] ?? t.tx_type}</span>
                  <span className="tx-detail">{t.description}</span>
                </div>
                <span className={`tx-amount ${amount >= 0 ? "tx-in" : "tx-out"}`}>
                  {amount >= 0 ? "+" : "−"}
                  {formatUsdc(Math.abs(amount))} USDC
                </span>
              </div>
            );
          })}
        </div>
      )}

      <h2 className="section-title">Recent gigs</h2>
      {performances.length === 0 ? (
        <p className="empty">Play your first gig to see it here.</p>
      ) : (
        <div className="tx-list">
          {performances.map((p) => (
            <div key={p.id} className="tx-row">
              <div>
                <span className="tx-desc">Performance</span>
                <span className="tx-detail">
                  Quality {p.quality}% · +{p.xp} XP · {new Date(p.played_at).toLocaleString()}
                </span>
              </div>
              <span className="tx-amount tx-in">+{formatUsdc(Number(p.payout_usdc))} USDC</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

import { useState } from "react";

function DepositForm({
  chainId,
  sessionToken,
  onNotice,
}: {
  chainId: number;
  sessionToken: string;
  onNotice: (kind: "good" | "bad", msg: string) => void;
}) {
  const [txHash, setTxHash] = useState("");
  const [checking, setChecking] = useState(false);

  async function verify() {
    setChecking(true);
    try {
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/verify-deposit`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${sessionToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ txHash: txHash.trim(), chainId }),
      });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) {
        onNotice("bad", body.error ?? "Verification failed. Please try again.");
      } else {
        onNotice("good", body.message ?? "Deposit verified.");
        setTxHash("");
        window.setTimeout(() => window.location.reload(), 1200);
      }
    } catch {
      onNotice("bad", "Network hiccup. Please try again.");
    } finally {
      setChecking(false);
    }
  }

  return (
    <div className="deposit-form">
      <input
        value={txHash}
        onChange={(e) => setTxHash(e.target.value)}
        placeholder="0x… transaction hash"
      />
      <button className="btn btn-secondary" onClick={verify} disabled={checking || txHash.trim().length < 10}>
        {checking ? "Verifying…" : "Verify deposit"}
      </button>
    </div>
  );
}
