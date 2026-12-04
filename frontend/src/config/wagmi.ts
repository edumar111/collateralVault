import { createConfig, http } from "wagmi";
import { arbitrum } from "wagmi/chains";
import { injected } from "wagmi/connectors";

// Optional custom RPC; defaults to Arbitrum's public endpoint.
const rpcUrl = process.env.NEXT_PUBLIC_ARBITRUM_RPC_URL || undefined;

export const config = createConfig({
  chains: [arbitrum],
  connectors: [injected()],
  transports: { [arbitrum.id]: http(rpcUrl, { batch: true }) },
  ssr: true,
});

declare module "wagmi" {
  interface Register {
    config: typeof config;
  }
}
