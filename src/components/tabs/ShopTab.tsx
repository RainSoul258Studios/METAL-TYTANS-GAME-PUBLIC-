import { formatUsdc } from "../../lib/format";
import type { Gear } from "../../lib/types";

interface Props {
  gear: Gear[];
  ownedGearIds: Set<string>;
  busy: boolean;
  buyGear: (item: Gear) => void;
}

export function ShopTab({ gear, ownedGearIds, busy, buyGear }: Props) {
  if (gear.length === 0) return <p className="empty">Loading the shop…</p>;

  return (
    <div>
      <div className="section-head">
        <h2>Gear Shop</h2>
        <p className="hint">
          Gear boosts the quality of every new song you record. Owned items
          power your rig permanently.
        </p>
      </div>

      <div className="card-grid">
        {gear.map((g) => {
          const owned = ownedGearIds.has(g.id);
          return (
            <div key={g.id} className={`card gear-card rarity-${g.rarity}`}>
              <div className="card-top">
                <h3>{g.name}</h3>
                <span className={`rarity-badge rarity-${g.rarity}`}>{g.rarity}</span>
              </div>
              {g.description && <p className="flavor">{g.description}</p>}
              <div className="card-stats">
                <span>{g.slot}</span>
                <span>Song quality +{g.stat_boost * 2}</span>
              </div>
              <button
                className="btn btn-primary"
                disabled={busy || owned}
                onClick={() => buyGear(g)}
              >
                {owned ? "Owned" : `Buy — ${formatUsdc(Number(g.price_usdc))} USDC`}
              </button>
            </div>
          );
        })}
      </div>
    </div>
  );
}
