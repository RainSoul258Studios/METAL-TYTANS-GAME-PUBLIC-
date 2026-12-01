/*
# Metal Titans game — initial database

1. Summary
   Creates the first three tables for the Metal Titans game: player profiles,
   a catalog of game items, and each player's inventory. This is the foundation
   for saving game progress to the cloud.

2. New Tables
   - `profiles`
     - `id` (uuid, primary key, matches the signed-in user's id)
     - `display_name` (text, shown to other players, max 40 chars)
     - `level` (integer, starts at 1, prevents negative values)
     - `xp` (integer, starts at 0, prevents negative values)
     - `coins` (integer, starts at 0, prevents negative values)
     - `created_at` / `updated_at` (timestamps, maintained automatically)
   - `items`
     - `id` (uuid, primary key)
     - `slug` (text, unique short name like "iron_sword")
     - `name` (text, shown in game)
     - `description` (text, optional)
     - `rarity` (text: common / rare / epic / legendary)
     - `stats` (jsonb, free-form numbers like damage or armor)
   - `inventory`
     - `id` (uuid, primary key)
     - `user_id` (uuid, owner of the item stack, defaults to signed-in user)
     - `item_id` (uuid, references `items`, removed when the item is removed)
     - `quantity` (integer, at least 1)

3. Modified Tables
   - None. This is the first migration.

4. Security
   - RLS enabled on all three tables.
   - `profiles`: each signed-in player can read/update only their own row and
     insert their own row on first sign-in. Others can read nothing.
   - `items`: catalog is developer-managed — signed-in players can read it,
     but only the service role can write it.
   - `inventory`: each signed-in player can read/insert/update/delete only
     their own stacks.
   - Grants issued only for the roles the policies target.

5. Notes
   - `user_id` columns default to `auth.uid()` so clients can insert without
     passing the owner explicitly.
   - All statements are idempotent (safe to re-run).
*/

-- Auto-create a profile row whenever someone signs up
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name)
  VALUES (NEW.id, split_part(NEW.email, '@', 1))
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Keep updated_at fresh on profiles
CREATE OR REPLACE FUNCTION public.touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- ------------------------------------------------------------------
-- profiles
-- ------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name text NOT NULL CHECK (char_length(display_name) BETWEEN 1 AND 40),
  level integer NOT NULL DEFAULT 1 CHECK (level >= 1),
  xp integer NOT NULL DEFAULT 0 CHECK (xp >= 0),
  coins integer NOT NULL DEFAULT 0 CHECK (coins >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

DROP TRIGGER IF EXISTS profiles_touch_updated_at ON public.profiles;
CREATE TRIGGER profiles_touch_updated_at
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE ON public.profiles TO authenticated;
GRANT SELECT ON public.profiles TO service_role;

DROP POLICY IF EXISTS "profiles_select_own" ON public.profiles;
CREATE POLICY "profiles_select_own" ON public.profiles
FOR SELECT TO authenticated
USING (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
FOR INSERT TO authenticated
WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
FOR UPDATE TO authenticated
USING (auth.uid() = id)
WITH CHECK (auth.uid() = id);

-- ------------------------------------------------------------------
-- items (shared catalog, developer-managed)
-- ------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name text NOT NULL,
  description text,
  rarity text NOT NULL DEFAULT 'common'
    CHECK (rarity IN ('common', 'rare', 'epic', 'legendary')),
  stats jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.items ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.items TO authenticated;
GRANT SELECT ON public.items TO service_role;

DROP POLICY IF EXISTS "items_select_authenticated" ON public.items;
CREATE POLICY "items_select_authenticated" ON public.items
FOR SELECT TO authenticated
USING (true);

-- ------------------------------------------------------------------
-- inventory
-- ------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.inventory (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  item_id uuid NOT NULL REFERENCES public.items(id) ON DELETE CASCADE,
  quantity integer NOT NULL DEFAULT 1 CHECK (quantity >= 1),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, item_id)
);

CREATE INDEX IF NOT EXISTS inventory_user_id_idx ON public.inventory (user_id);

ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.inventory TO authenticated;
GRANT SELECT ON public.inventory TO service_role;

DROP POLICY IF EXISTS "inventory_select_own" ON public.inventory;
CREATE POLICY "inventory_select_own" ON public.inventory
FOR SELECT TO authenticated
USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "inventory_insert_own" ON public.inventory;
CREATE POLICY "inventory_insert_own" ON public.inventory
FOR INSERT TO authenticated
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "inventory_update_own" ON public.inventory;
CREATE POLICY "inventory_update_own" ON public.inventory
FOR UPDATE TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "inventory_delete_own" ON public.inventory;
CREATE POLICY "inventory_delete_own" ON public.inventory
FOR DELETE TO authenticated
USING (auth.uid() = user_id);

-- Lock down the helper functions
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.touch_updated_at() FROM PUBLIC, anon;
