import { useState } from "react";
import { formatUsdc } from "../../lib/format";
import type { Profile, Song } from "../../lib/types";

interface Props {
  songs: Song[];
  profile: Profile | null;
  busy: boolean;
  writeSong: (title: string) => void;
  collectRoyalties: () => void;
}

export function StudioTab({ songs, profile, busy, writeSong, collectRoyalties }: Props) {
  const [title, setTitle] = useState("");
  const pending = songs.reduce((sum, s) => sum + Number(s.royalty_pending_usdc), 0);

  function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!title.trim()) return;
    writeSong(title.trim());
    setTitle("");
  }

  return (
    <div>
      <div className="section-head">
        <h2>Studio</h2>
        <p className="hint">
          A studio session costs 5.00 USDC. Better gear means higher-quality
          songs — and higher-quality songs earn bigger royalties and bigger gig
          payouts.
        </p>
      </div>

      <form onSubmit={submit} className="studio-form">
        <label className="field">
          <span>New song title</span>
          <input
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            placeholder="e.g. Chrome Thunder"
            maxLength={80}
            required
          />
        </label>
        <button
          type="submit"
          className="btn btn-primary"
          disabled={busy || !!profile && profile.usdc_balance < 5}
        >
          Record for 5.00 USDC
        </button>
      </form>

      <div className="royalty-bar">
        <div>
          <span className="stat-label">Royalties ready</span>
          <span className="royalty-total">{formatUsdc(pending)} USDC</span>
        </div>
        <button
          className="btn btn-secondary"
          onClick={collectRoyalties}
          disabled={busy || pending <= 0}
        >
          Collect royalties
        </button>
      </div>

      {songs.length === 0 ? (
        <p className="empty">No songs yet. Record your first track above.</p>
      ) : (
        <div className="song-list">
          {songs.map((s) => (
            <div key={s.id} className="card song-card">
              <div className="card-top">
                <h3>{s.title}</h3>
                <span className={`quality-badge ${s.quality >= 70 ? "q-high" : s.quality >= 40 ? "q-mid" : "q-low"}`}>
                  Quality {s.quality}%
                </span>
              </div>
              <div className="card-stats">
                <span>Pending royalties: {formatUsdc(Number(s.royalty_pending_usdc))} USDC</span>
                <span>Lifetime earned: {formatUsdc(Number(s.royalty_earned_usdc))} USDC</span>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
