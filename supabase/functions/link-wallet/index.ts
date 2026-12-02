import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { verifyMessage } from "npm:viem@2.21.0";
import { errorResponse, json } from "../_shared/http.ts";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const SUPPORTED_CHAINS = JSON.parse(Deno.env.get("CHAIN_CONFIG") ?? "[]") as {
  chainId: number;
}[];

function originAllowed(req: Request): boolean {
  const gameOrigin = Deno.env.get("GAME_ORIGIN");
  if (!gameOrigin) return true;
  const origin = req.headers.get("origin");
  return origin === gameOrigin;
}

async function requireUser(req: Request): Promise<string | null> {
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data, error } = await supabase.auth.getUser(token);
  if (error || !data?.user) return null;
  return data.user.id;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return json(null, 200);

  try {
    if (req.method !== "POST") return errorResponse("Method not allowed", 405);
    if (!originAllowed(req)) return errorResponse("Forbidden", 403);

    const userId = await requireUser(req);
    if (!userId) return errorResponse("Sign in required", 401);

    const body = await req.json().catch(() => null);
    const address = typeof body?.address === "string" ? body.address.trim() : "";
    const chainId = Number(body?.chainId);
    const signature = typeof body?.signature === "string" ? body.signature : "";

    if (!/^0x[0-9a-fA-F]{40}$/.test(address)) {
      return errorResponse("Invalid wallet address");
    }
    if (!SUPPORTED_CHAINS.some((c) => c.chainId === chainId)) {
      return errorResponse("Unsupported chain");
    }
    if (!signature.startsWith("0x") || signature.length < 100) {
      return errorResponse("Invalid signature");
    }

    // Ownership proof: the player must sign a message that embeds their
    // account id, so a stolen token alone cannot hijack someone else's
    // wallet (and a wallet owner who never signed cannot be linked).
    const message = `Metal Titans — link wallet\nAccount: ${userId}`;
    const valid = await verifyMessage({
      address: address as `0x${string}`,
      message,
      signature: signature as `0x${string}`,
    });
    if (!valid) {
      return errorResponse("Signature did not match — link the wallet from the game");
    }

    const { error: upsertError } = await supabase
      .from("wallet_links")
      .upsert(
        { user_id: userId, address: address.toLowerCase(), chain_id: chainId },
        { onConflict: "user_id" }
      );

    if (upsertError) {
      if (upsertError.code === "23505") {
        return errorResponse("That wallet is already linked to another player");
      }
      console.error("wallet_links upsert failed:", upsertError.message);
      return errorResponse("Could not link the wallet right now", 502);
    }

    return json({ address: address.toLowerCase(), chainId });
  } catch (err) {
    console.error("link-wallet error:", err);
    return errorResponse("Could not link the wallet right now", 502);
  }
});
