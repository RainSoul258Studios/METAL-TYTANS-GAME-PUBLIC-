import { useState } from "react";
import { formatUsdc } from "../../lib/format";
import type { Profile, Song, Venue } from "../../lib/types";

interface Props {
  venues: Venue[];
  songs: Song[];
  profile: Profile | null;
  busy: boolean;
  playGig: (venue: Venue, song: Song | null) => void;
}

export function GigsTab({ venues, songs, profile, busy, playGig }: Props) {
  const [selectedSongId, setSelectedSongId] = useState<string>("none");

  if (venues.length === 0) {
    return <p className="empty">Loading venues…</p>;
  }

  return (
    <div>
      <div className="section-head">
        <h2>Tonight's Bookings</h2>
        <p className="hint">
          Pick the song to headline with, then hit a venue. Bigger stages pay
          more USDC but cost more energy.
        </p>
      </div>

      <label className="field song-picker">
        <span>Headline song</span>
        <select
          value={selectedSongId}
          onChange={(e) => setSelectedSongId(e.target.value)}
          disabled={busy}
        >
          <option value="none">Crowd favorites (no song)</option>
          {songs.map((s) => (
            <option key={s.id} value={s.id}>
              {s.title} — quality {s.quality}%
            </option>
          ))}
        </select>
      </label>

      <div className="card-grid">
        {venues.map((v) => {
          const locked = !!profile && profile.level < v.min_level;
          const tooTired = !!profile && profile.energy < v.energy_cost;
          const song = songs.find((s) => s.id === selectedSongId) ?? null;
          return (
            <div key={v.id} className={`card venue-card tier-${v.tier}`}>
              <div className="card-top">
                <h3>{v.name}</h3>
                <span className={`tier-badge tier-${v.tier}`}>{v.tier}</span>
              </div>
              {v.flavor && <p className="flavor">{v.flavor}</p>}
              <div className="card-stats">
                <span>Payout ≈ {formatUsdc(v.payout_usdc * 0.7)}–{formatUsdc(v.payout_usdc * 1.3)} USDC</span>
                <span>Energy −{v.energy_cost}</span>
                <span>Level {v.min_level}+</span>
              </div>
              <button
                className="btn btn-primary"
                disabled={busy || locked || tooTired}
                onClick={() => playGig(v, song)}
              >
                {locked
                  ? `Unlocks at level ${v.min_level}`
                  : tooTired
                    ? "Need more energy"
                    : "Play the gig"}
              </button>
            </div>
          );
        })}
      </div>
    </div>
  );
}
