import { useState } from "react";
import { supabase } from "../lib/supabase";

type Mode = "signin" | "signup";

export function AuthScreen() {
  const [mode, setMode] = useState<Mode>("signin");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setInfo(null);
    setBusy(true);

    try {
      if (mode === "signup") {
        const { error } = await supabase.auth.signUp({ email, password });
        if (error) {
          setError(
            error.message === "User already registered"
              ? "That email is already registered. Try signing in instead."
              : "Could not create the account. Please try again."
          );
          return;
        }
        setInfo("Account created — you're in. Turn it up.");
      } else {
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        if (error) {
          setError("Wrong email or password. Please try again.");
          return;
        }
      }
    } catch {
      setError("Network hiccup. Please try again.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="auth-screen">
      <div className="auth-card">
        <h1 className="auth-logo">METAL TITANS</h1>
        <p className="auth-tagline">Book gigs. Write riffs. Stack USDC.</p>

        <form onSubmit={handleSubmit} className="auth-form">
          <label className="field">
            <span>Email</span>
            <input
              type="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="you@band.com"
              autoComplete="email"
              required
            />
          </label>
          <label className="field">
            <span>Password</span>
            <input
              type="password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              placeholder="Minimum 6 characters"
              autoComplete={mode === "signup" ? "new-password" : "current-password"}
              minLength={6}
              required
            />
          </label>

          {error && <div className="msg msg-error">{error}</div>}
          {info && <div className="msg msg-info">{info}</div>}

          <button type="submit" className="btn btn-primary" disabled={busy}>
            {busy ? "One moment…" : mode === "signup" ? "Start your band" : "Sign in"}
          </button>
        </form>

        <button
          type="button"
          className="link-btn"
          onClick={() => {
            setMode(mode === "signin" ? "signup" : "signin");
            setError(null);
            setInfo(null);
          }}
        >
          {mode === "signin"
            ? "No account yet? Start your band"
            : "Already have an account? Sign in"}
        </button>

        <p className="auth-note">
          New bands get a 25.00 USDC welcome bonus to hit the studio.
        </p>
      </div>
    </div>
  );
}
