import { useCallback, useEffect, useState } from "react";
import { formatUsdc } from "../../lib/format";
import { connectWallet, getInjectedProvider } from "../../lib/web3";

export interface ChainInfo {
  chainId: number;
  name: string;
  confirmations: number;
}

interface Props {
  sessionToken: string;
  linkedAddress: string | null;
  linkedChainId: number | null;
  onLinked: (address: string, chainId: number) => void;
  onError: (msg: string) => void;
}

export function WalletConnect({
  sessionToken,
  linkedAddress,
  linkedChainId,
  onLinked,
  onError,
}: Props) {
  const [hasProvider, setHasProvider] = useState<boolean | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    setHasProvider(!!getInjectedProvider());
  }, []);

  const link = useCallback(async () => {
    setBusy(true);
    try {
      const { address, chainId } = await connectWallet();
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/link-wallet`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${sessionToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ address, chainId }),
      });
      const body = await res.json().catch(() => ({}));
      if (!res.ok) {
        onError(body.error ?? "Could not link the wallet. Please try again.");
        return;
      }
      onLinked(address, chainId);
    } catch (err) {
      const code = (err as { code?: string }).code;
      if (code === "NO_WALLET") {
        onError("No Web3 wallet found. Install MetaMask to connect.");
      } else {
        onError("Wallet connection was cancelled.");
      }
    } finally {
      setBusy(false);
    }
  }, [onError, onLinked, sessionToken]);

  if (linkedAddress) {
    return (
      <div className="wallet-connected">
        <span className="stat-label">Connected wallet</span>
        <span className="wallet-address">{linkedAddress}</span>
        {linkedChainId !== null && (
          <span className="stat-label">chain {linkedChainId}</span>
        )}
      </div>
    );
  }

  if (hasProvider === false) {
    return (
      <div className="wallet-connected">
        <span className="stat-label">No Web3 wallet detected</span>
        <span className="wallet-sub">
          Install MetaMask or a compatible wallet to deposit or withdraw real USDC.
        </span>
      </div>
    );
  }

  return (
    <button className="btn btn-secondary" onClick={link} disabled={busy || hasProvider === null}>
      {busy ? "Connecting…" : "Connect Web3 wallet"}
    </button>
  );
}
