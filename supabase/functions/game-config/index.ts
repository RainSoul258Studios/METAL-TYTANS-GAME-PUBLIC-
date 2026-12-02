import { createClient } from "npm:@supabase/supabase-js@2.45.4";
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

// Operator-managed chain list. Keys in Supabase secrets:
//   TREASURY_ADDRESS, CHAIN_CONFIG (JSON array), GAME_ORIGIN
const treasuryAddress = Deno.env.get("TREASURY_ADDRESS") ?? "";
const chains: ChainConfig[] = JSON.parse(Deno.env.get("CHAIN_CONFIG") ?? "[]");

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
    if (req.method !== "GET") return errorResponse("Method not allowed", 405);
    if (!originAllowed(req)) return errorResponse("Forbidden", 403);

    const userId = await requireUser(req);
    if (!userId) return errorResponse("Sign in required", 401);

    return json({
      treasuryAddress,
      chains: chains.map((c) => ({
        chainId: c.chainId,
        name: c.name,
        confirmations: c.confirmations,
      })),
    });
  } catch {
    return errorResponse("Something went wrong", 500);
  }
});
