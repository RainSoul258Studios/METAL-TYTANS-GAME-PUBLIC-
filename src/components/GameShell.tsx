import { useCallback, useEffect, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "../lib/supabase";
import { formatUsdc } from "../lib/format";
import type {
  Gear,
  Performance,
  PlayerGear,
  Profile,
  Song,
  Transaction,
  Venue,
} from "../lib/types";
import { GigsTab } from "./tabs/GigsTab";
import { StudioTab } from "./tabs/StudioTab";
import { ShopTab } from "./tabs/ShopTab";
import { WalletTab } from "./tabs/WalletTab";

type Tab = "gigs" | "studio" | "shop" | "wallet";

export function GameShell({ session }: { session: Session }) {
  const [tab, setTab] = useState<Tab>("gigs");
  const [profile, setProfile] = useState<Profile | null>(null);
  const [venues, setVenues] = useState<Venue[]>([]);
  const [gear, setGear] = useState<Gear[]>([]);
  const [ownedGear, setOwnedGear] = useState<PlayerGear[]>([]);
  const [songs, setSongs] = useState<Song[]>([]);
  const [performances, setPerformances] = useState<Performance[]>([]);
  const [transactions, setTransactions] = useState<Transaction[]>([]);
  const [toast, setToast] = useState<{ kind: "good" | "bad"; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const showToast = useCallback((kind: "good" | "bad", text: string) => {
    setToast({ kind, text });
    window.setTimeout(() => setToast(null), 4000);
  }, []);

  const refreshProfile = useCallback(async () => {
    // recover energy for elapsed time before reading the profile
    await supabase.rpc("sync_energy");
    const { data, error } = await supabase
      .from("profiles")
      .select("id, display_name, level, xp, usdc_balance, energy")
      .eq("id", session.user.id)
      .maybeSingle();
    if (!error && data) setProfile(data as Profile);
  }, [session.user.id]);

  const refreshOwned = useCallback(async () => {
    const [ownedRes, songsRes, perfRes, txRes] = await Promise.all([
      supabase.from("player_gear").select("*").eq("user_id", session.user.id),
      supabase.from("songs").select("*").eq("user_id", session.user.id).order("created_at", { ascending: false }),
      supabase
        .from("performances")
        .select("*")
        .eq("user_id", session.user.id)
        .order("played_at", { ascending: false })
        .limit(20),
      supabase
        .from("transactions")
        .select("*")
        .eq("user_id", session.user.id)
        .order("created_at", { ascending: false })
        .limit(50),
    ]);
    if (!ownedRes.error && ownedRes.data) setOwnedGear(ownedRes.data as PlayerGear[]);
    if (!songsRes.error && songsRes.data) setSongs(songsRes.data as Song[]);
    if (!perfRes.error && perfRes.data) setPerformances(perfRes.data as Performance[]);
    if (!txRes.error && txRes.data) setTransactions(txRes.data as Transaction[]);
  }, [session.user.id]);

  useEffect(() => {
    refreshProfile();
    refreshOwned();

    supabase
      .from("venues")
      .select("*")
      .order("min_level")
      .then(({ data, error }) => {
        if (!error && data) setVenues(data as Venue[]);
      });

    supabase
      .from("gear")
      .select("*")
      .order("price_usdc")
      .then(({ data, error }) => {
        if (!error && data) setGear(data as Gear[]);
      });
  }, [refreshProfile, refreshOwned]);

  async function runAction(fn: () => PromiseLike<{ error: { message: string } | null }>) {
    setBusy(true);
    try {
      const { error } = await fn();
      if (error) {
        showToast("bad", friendlyError(error.message));
        await refreshProfile();
        return false;
      }
      await Promise.all([refreshProfile(), refreshOwned()]);
      return true;
    } catch {
      showToast("bad", "Something went wrong. Please try again.");
      return false;
    } finally {
      setBusy(false);
    }
  }

  async function playGig(venue: Venue, song: Song | null): Promise<void> {
    const ok = await runAction(() =>
      supabase.rpc("play_gig", { p_venue_id: venue.id, p_song_id: song?.id ?? null })
    );
    if (ok) showToast("good", `Killer set at ${venue.name}! USDC added to your wallet.`);
  }

  async function writeSong(title: string): Promise<void> {
    const ok = await runAction(() => supabase.rpc("write_song", { p_title: title }));
    if (ok) showToast("good", `"${title}" is ready. Play it live to earn royalties.`);
  }

  async function collectRoyalties(): Promise<void> {
    const ok = await runAction(() => supabase.rpc("collect_royalties"));
    if (ok) showToast("good", "Royalties collected into your USDC wallet.");
  }

  async function buyGear(item: Gear): Promise<void> {
    const ok = await runAction(() => supabase.rpc("buy_gear", { p_gear_id: item.id }));
    if (ok) showToast("good", `${item.name} added to your rig.`);
  }

  async function signOut(): Promise<void> {
    await supabase.auth.signOut();
  }

  const ownedGearIds = new Set(ownedGear.map((og) => og.gear_id));

  return (
    <div className="shell">
      <header className="topbar">
        <div className="topbar-brand">METAL TITANS</div>
        {profile && (
          <div className="topbar-stats">
            <div className="stat-pill stat-usdc" title="Your USDC wallet balance">
              <span className="stat-label">USDC</span>
              <span className="stat-value">{formatUsdc(profile.usdc_balance)}</span>
            </div>
            <div className="stat-pill" title="Energy — gigs cost energy">
              <span className="stat-label">Energy</span>
              <span className="stat-value">{profile.energy}/100</span>
            </div>
            <div className="stat-pill" title="Level">
              <span className="stat-label">Lv</span>
              <span className="stat-value">{profile.level}</span>
            </div>
            <button className="btn btn-ghost" onClick={signOut} disabled={busy}>
              Sign out
            </button>
          </div>
        )}
      </header>

      <div className="energy-bar" aria-hidden>
        <div
          className="energy-fill"
          style={{ width: profile ? `${profile.energy}%` : "0%" }}
        />
      </div>

      <nav className="tabs" role="tablist">
        {(
          [
            ["gigs", "Gigs"],
            ["studio", "Studio"],
            ["shop", "Gear Shop"],
            ["wallet", "Wallet"],
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            role="tab"
            aria-selected={tab === id}
            className={`tab ${tab === id ? "tab-active" : ""}`}
            onClick={() => setTab(id)}
          >
            {label}
          </button>
        ))}
      </nav>

      <main className="content">
        {tab === "gigs" && (
          <GigsTab
            venues={venues}
            songs={songs}
            profile={profile}
            busy={busy}
            playGig={playGig}
          />
        )}
        {tab === "studio" && (
          <StudioTab
            songs={songs}
            profile={profile}
            busy={busy}
            writeSong={writeSong}
            collectRoyalties={collectRoyalties}
          />
        )}
        {tab === "shop" && (
          <ShopTab gear={gear} ownedGearIds={ownedGearIds} busy={busy} buyGear={buyGear} />
        )}
        {tab === "wallet" && (
          <WalletTab
            profile={profile}
            transactions={transactions}
            performances={performances}
          />
        )}
      </main>

      {toast && <div className={`toast toast-${toast.kind}`}>{toast.text}</div>}
    </div>
  );
}

function friendlyError(raw: string): string {
  if (raw.includes("energy")) return "Not enough energy — let the band rest.";
  if (raw.includes("Level up")) return "That venue needs a higher level.";
  if (raw.includes("Insufficient USDC")) return "Not enough USDC in your wallet.";
  if (raw.includes("already own")) return "You already own that gear.";
  if (raw.includes("title")) return "Song titles must be 1-80 characters.";
  if (raw.includes("No royalties")) return "No royalties waiting to be collected.";
  return "That didn't work. Please try again.";
}
