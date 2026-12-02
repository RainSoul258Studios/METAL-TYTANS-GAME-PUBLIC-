import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { verifyMessage } from "npm:viem@2.21.0";
import { errorResponse, json } from "../_shared/http.ts";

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
const MIN_DEPOSIT = 1;

const TRANSFER_TOPIC =
  "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef";

function padAddress(addr: string): string {
  return "0x" + addr.toLowerCase().replace(/^0x/, "").padStart(64, "0");
}

function hexToBigInt(hex: string): bigint {
  return BigInt(hex);
}

function amountToUnits(amount: string): bigint {
  // USDC uses 6 decimals
  const [whole, frac = ""] = amount.split(".");
  const fracPadded = (frac + "000000").slice(0, 6);
  return BigInt(whole) * 1_000_000n + BigInt(fracPadded);
}

async function rpcCall(url: string, method: string, params: unknown[]): Promise<unknown> {
  const res = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
  });
  if (!res.ok) throw new Error(`rpc ${method} failed`);
  const body = await res.json();
  if (body.error) throw new Error(`rpc ${method} error`);
  return body.result;
}

async function requireUser(req: Request): Promise<string | null> {
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data, error } = await supabase.auth.getUser(token);
  if (error || !data?.user) return null;
  return data.user.id;
}

function getChain(chainId: number): ChainConfig | undefined {
  return chains.find((c) => c.chainId === chainId);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return json(null, 200);

  try {
    if (req.method !== "POST") return errorResponse("Method not allowed", 405);

    const userId = await requireUser(req);
    if (!userId) return errorResponse("Sign in required", 401);

    const body = await req.json().catch(() => null);
    const txHash = typeof body?.txHash === "string" ? body.txHash.trim() : "";
    const chainId = Number(body?.chainId);

    if (!/^0x[0-9a-fA-F]{64}$/.test(txHash)) {
      return errorResponse("Invalid transaction hash");
    }
    const chain = getChain(chainId);
    if (!chain) return errorResponse("Unsupported chain");

    // Replay protection: the same tx can never be claimed twice
    const { data: existing } = await supabase
      .from("deposits")
      .select("id, user_id, status")
      .eq("chain_id", chainId)
      .eq("tx_hash", txHash)
      .maybeSingle();
    if (existing) {
      if (existing.user_id !== userId) {
        return errorResponse("This transaction was already claimed");
      }
      return json({
        status: existing.status,
        message:
          existing.status === "credited"
            ? "This deposit was already credited"
            : "This deposit is already being processed",
      });
    }

    // ---- verify on-chain, from the server only ----
    const receipt = (await rpcCall(chain.rpcHttpUrl, "eth_getTransactionReceipt", [txHash])) as {
      status: string | null;
      blockNumber: string | null;
      from: string | null;
      logs: {
        address: string;
        topics: string[];
        data: string;
      }[];
    } | null;

    if (!receipt) {
      return errorResponse("Transaction not found yet — wait for it to be mined");
    }
    if (receipt.status !== "0x1") {
      return errorResponse("That transaction failed on-chain");
    }

    const currentBlock = hexToBigInt(
      (await rpcCall(chain.rpcHttpUrl, "eth_blockNumber", [])) as string
    );
    const txBlock = hexToBigInt(receipt.blockNumber ?? "0x0");
    const confirmations = currentBlock - txBlock;
    if (confirmations < BigInt(chain.confirmations)) {
      return json({
        status: "confirmed",
        message: `Waiting for confirmations (${confirmations}/${chain.confirmations})`,
      });
    }

    // find a USDC Transfer log addressed to the treasury
    const treasury = (Deno.env.get("TREASURY_ADDRESS") ?? "").toLowerCase();
    const log = receipt.logs.find(
      (l) =>
        l.address.toLowerCase() === chain.usdcContract.toLowerCase() &&
        l.topics[0]?.toLowerCase() === TRANSFER_TOPIC &&
        l.topics[2] === padAddress(treasury)
    );
    if (!log) {
      return errorResponse("No USDC transfer to the game treasury found in that transaction");
    }

    const amountUnits = hexToBigInt(log.data);
    if (amountUnits < amountToUnits(String(MIN_DEPOSIT))) {
      return errorResponse(`Minimum deposit is ${MIN_DEPOSIT} USDC`);
    }
    const amount = Number(amountUnits) / 1e6;

    // credit: insert deposit row + ledger + balance in one database call
    const { data: creditResult, error: rpcError } = await supabase.rpc("credit_deposit", {
      p_chain_id: chainId,
      p_tx_hash: txHash,
      p_from: receipt.from ?? "",
      p_to: treasury,
      p_amount: amount,
      p_block: Number(txBlock),
    });

    if (rpcError) {
      const msg = rpcError.message ?? "";
      if (msg.includes("already claimed")) {
        return json({ status: "credited", message: "Deposit already credited" });
      }
      console.error("credit_deposit failed:", msg);
      return errorResponse("Could not verify the deposit right now. Please try again.", 502);
    }

    return json({
      status: "credited",
      amount,
      message: `Deposit of ${amount.toFixed(2)} USDC credited to your game wallet`,
    });
  } catch (err) {
    console.error("verify-deposit error:", err);
    return errorResponse("Could not verify the deposit right now. Please try again.", 502);
  }
});
