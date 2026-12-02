import { formatUsdc } from "../../lib/format";
import type { Deposit, WithdrawalRequest } from "../../lib/types";

interface Props {
  deposits: Deposit[];
  withdrawals: WithdrawalRequest[];
  chainName: (chainId: number) => string;
}

export function CryptoHistory({ deposits, withdrawals, chainName }: Props) {
  const combined: { key: string; kind: "deposit" | "withdrawal"; row: Deposit | WithdrawalRequest }[] = [
    ...deposits.map((d) => ({ key: `d-${d.id}`, kind: "deposit" as const, row: d })),
    ...withdrawals.map((w) => ({ key: `w-${w.id}`, kind: "withdrawal" as const, row: w })),
  ].sort(
    (a, b) =>
      new Date(b.row.created_at).getTime() - new Date(a.row.created_at).getTime()
  );

  if (combined.length === 0) return null;

  return (
    <>
      <h2 className="section-title">Real USDC activity</h2>
      <div className="tx-list">
        {combined.map(({ key, kind, row }) => (
          <div key={key} className="tx-row">
            <div>
              <span className="tx-desc">
                {kind === "deposit" ? "Deposit" : "Withdrawal"} —{" "}
                {chainName(row.chain_id)}
              </span>
              <span className="tx-detail">
                {kind === "deposit"
                  ? `${(row as Deposit).status} · ${new Date(row.created_at).toLocaleString()}`
                  : `${(row as WithdrawalRequest).status} · to ${shortAddr((row as WithdrawalRequest).to_address)}`}
              </span>
            </div>
            <span
              className={`tx-amount ${
                kind === "deposit" ? "tx-in" : "tx-out"
              }`}
            >
              {kind === "deposit" ? "+" : "−"}
              {formatUsdc(Number(row.amount))} USDC
            </span>
          </div>
        ))}
      </div>
    </>
  );
}

function shortAddr(addr: string): string {
  return `${addr.slice(0, 6)}…${addr.slice(-4)}`;
}
