export interface Eip1193Provider {
  request(args: { method: string; params?: unknown[] | object }): Promise<unknown>;
  on?(event: string, handler: (...args: unknown[]) => void): void;
  removeListener?(event: string, handler: (...args: unknown[]) => void): void;
}

declare global {
  interface Window {
    ethereum?: Eip1193Provider;
  }
}

export function getInjectedProvider(): Eip1193Provider | null {
  return window.ethereum ?? null;
}

export async function connectWallet(): Promise<{ address: string; chainId: number; signature: string }> {
  const provider = getInjectedProvider();
  if (!provider) {
    throw Object.assign(new Error("no-wallet"), { code: "NO_WALLET" });
  }
  const addresses = (await provider.request({
    method: "eth_requestAccounts",
  })) as string[];
  if (!addresses || addresses.length === 0) {
    throw new Error("No account authorized");
  }
  const chainIdHex = (await provider.request({ method: "eth_chainId" })) as string;
  return {
    address: addresses[0],
    chainId: parseInt(chainIdHex, 16),
    signature: "",
  };
}

export async function signLinkMessage(
  account: string,
  message: string
): Promise<string> {
  const provider = getInjectedProvider();
  if (!provider) throw new Error("no-wallet");
  return (await provider.request({
    method: "personal_sign",
    params: [message, account],
  })) as string;
}

export async function switchChain(chainId: number): Promise<void> {
  const provider = getInjectedProvider();
  if (!provider) throw new Error("no-wallet");
  await provider.request({
    method: "wallet_switchEthereumChain",
    params: [{ chainId: `0x${chainId.toString(16)}` }],
  });
}

export function shortAddress(addr: string): string {
  return `${addr.slice(0, 6)}…${addr.slice(-4)}`;
}
