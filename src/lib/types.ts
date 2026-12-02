export interface Profile {
  id: string;
  display_name: string;
  level: number;
  xp: number;
  usdc_balance: number;
  energy: number;
}

export interface Venue {
  id: string;
  slug: string;
  name: string;
  tier: "basement" | "club" | "theater" | "arena" | "stadium";
  payout_usdc: number;
  energy_cost: number;
  min_level: number;
  flavor: string | null;
}

export interface Gear {
  id: string;
  slug: string;
  name: string;
  slot: "guitar" | "amp" | "drums" | "fx" | "merch";
  price_usdc: number;
  stat_boost: number;
  rarity: "common" | "rare" | "epic" | "legendary";
  description: string | null;
}

export interface PlayerGear {
  id: string;
  user_id: string;
  gear_id: string;
  price_paid_usdc: number;
  acquired_at: string;
}

export interface Song {
  id: string;
  user_id: string;
  title: string;
  quality: number;
  royalty_pending_usdc: number;
  royalty_earned_usdc: number;
  created_at: string;
}

export interface Performance {
  id: string;
  user_id: string;
  venue_id: string;
  song_id: string | null;
  payout_usdc: number;
  xp: number;
  quality: number;
  played_at: string;
}

export interface Transaction {
  id: string;
  user_id: string;
  tx_type: "signup_bonus" | "gig_payout" | "royalty" | "gear_purchase" | "studio_fee";
  amount_usdc: number;
  description: string;
  created_at: string;
}

export interface GigResult {
  payout_usdc: number;
  xp: number;
  balance_usdc: number;
  energy: number;
}
