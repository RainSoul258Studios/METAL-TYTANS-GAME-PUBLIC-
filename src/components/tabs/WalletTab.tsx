import { formatUsdc } from "../../lib/format";
import type { Performance, Profile, Transaction } from "../../lib/types";

interface Props {
  profile: Profile | null;
  transactions: Transaction[];
  performances: Performance[];
}

const TX_LABELS: Record<Transaction["tx_type"], string> = {
  signup_bonus: "Signup bonus",
  gig_payout: "Gig payout",
  royalty: "Royalties",
  gear_purchase: "Gear purchase",
  studio_fee: "Studio session",
};

export function WalletTab({ profile, transactions, performances }: Props) {
  if (!profile) return <p className="empty">Loading your wallet…</p>;

  return (
    <div>
      <div className="wallet-summary">
        <div className="wallet-balance">
          <span className="stat-label">Wallet balance</span>
          <span className="wallet-amount">{formatUsdc(profile.usdc_balance)} USDC</span>
        </div>
        <div className="wallet-side">
          <div>
            <span className="stat-label">Lifetime gigs</span>
            <span className="wallet-sub">{performances.length}</span>
          </div>
          <div>
            <span className="stat-label">Level / XP</span>
            <span className="wallet-sub">
              {profile.level} / {profile.xp}
            </span>
          </div>
        </div>
      </div>

      <h2 className="section-title">USDC Ledger</h2>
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
                  Quality {p.quality}% · +{p.xp} XP ·{" "}
                  {new Date(p.played_at).toLocaleString()}
                </span>
              </div>
              <span className="tx-amount tx-in">
                +{formatUsdc(Number(p.payout_usdc))} USDC
              </span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
