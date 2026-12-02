import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { errorResponse, json } from "../_shared/http.ts";

// Operator-only payout job: pays pending withdrawal requests on-chain from
// the treasury hot wallet, then marks them paid — or refunds the player's
// in-game balance if the on-chain transfer fails.

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

interface ChainConfig {
  chainId: number;
  name: string;
  rpcHttpUrl: string;
  usdcContract: string;
  confirmations: number;
}

const chains: ChainConfig[] = JSON.parse(Deno.env.get("CHAIN_CONFIG") ?? "[]");
const treasuryKey = Deno.env.get("TREASURY_PRIVATE_KEY") ?? "";

const ERC20_ABI = [
  "function transfer(address to, uint256 amount) returns (bool)",
];

import { privateKeyToAccount } from "npm:viem@2.21.0/accounts";
import { encodeFunctionData, createPublicClient, createWalletClient, http, parseUnits, defineChain } from "npm:viem@2.21.0";

async function requireOperator(req: Request): Promise<boolean> {
  const secret = Deno.env.get("OPERATOR_SECRET") ?? "";
  const provided = req.headers.get("x-operator-secret") ?? "";
  return secret.length > 0 && provided === secret;
}

function getChain(chainId: number) {
  const cfg = chains.find((c) => c.chainId === chainId);
  if (!cfg) return undefined;
  return {
    cfg,
    viemChain: defineChain({
      id: cfg.chainId,
      name: cfg.name,
      nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
      rpcUrls: { default: { http: [cfg.rpcHttpUrl] } },
    }),
  };
}

async function payWithdrawal(
  cfg: ChainConfig,
  viemChain: ReturnType<typeof defineChain>,
  toAddress: `0x${string}`,
  amount: string,
): Promise<string> {
  const account = privateKeyToAccount(treasuryKey as `0x${string}`);
  const walletClient = createWalletClient({
    account,
    chain: viemChain,
    transport: http(cfg.rpcHttpUrl),
  });
  const publicClient = createPublicClient({ chain: viemChain, transport: http(cfg.rpcHttpUrl) });

  const hash = await walletClient.sendTransaction({
    to: cfg.usdcContract as `0x${string}`,
    data: encodeFunctionData({
      abi: ERC20_ABI,
      functionName: "transfer",
      args: [toAddress, parseUnits(amount, 6)],
    }),
    gas: 80_000n,
  });

  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  if (receipt.status !== "success") {
    throw new Error("transfer reverted");
  }
  return hash;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return json(null, 200);

  try {
    if (!treasuryKey) return errorResponse("Payout wallet not configured", 503);
    if (!(await requireOperator(req))) return errorResponse("Forbidden", 403);

    const body = await req.json().catch(() => ({}));
    const limit = Math.min(Number(body?.limit) || 10, 50);

    const { data: pending, error } = await supabase
      .from("withdrawal_requests")
      .select("id, user_id, chain_id, to_address, amount")
      .eq("status", "pending")
      .order("created_at")
      .limit(limit);

    if (error) return errorResponse("Could not load pending withdrawals", 500);
    if (!pending || pending.length === 0) return json({ processed: 0, paid: 0, refunded: 0 });

    let paid = 0;
    let refunded = 0;
    const results: { id: string; status: string; txHash?: string; reason?: string }[] = [];

    for (const w of pending) {
      const chainInfo = getChain(w.chain_id);
      if (!chainInfo) {
        await supabase.rpc("finalize_withdrawal", {
          p_request_id: w.id,
          p_paid: false,
          p_tx_hash: null,
          p_reason: "Unsupported chain",
        });
        refunded++;
        results.push({ id: w.id, status: "refunded", reason: "Unsupported chain" });
        continue;
      }

      try {
        const txHash = await payWithdrawal(
          chainInfo.cfg,
          chainInfo.viemChain,
          w.to_address as `0x${string}`,
          String(w.amount),
        );
        await supabase.rpc("finalize_withdrawal", {
          p_request_id: w.id,
          p_paid: true,
          p_tx_hash: txHash,
          p_reason: null,
        });
        paid++;
        results.push({ id: w.id, status: "paid", txHash });
      } catch (err) {
        const reason = err instanceof Error ? err.message : "transfer failed";
        await supabase.rpc("finalize_withdrawal", {
          p_request_id: w.id,
          p_paid: false,
          p_tx_hash: null,
          p_reason: reason.slice(0, 200),
        });
        refunded++;
        results.push({ id: w.id, status: "refunded", reason });
      }
    }

    return json({ processed: pending.length, paid, refunded, results });
  } catch (err) {
    console.error("process-withdrawals error:", err);
    return errorResponse("Payout job failed", 500);
  }
});
