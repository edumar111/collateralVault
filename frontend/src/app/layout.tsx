import type { Metadata } from "next";
import type { ReactNode } from "react";
import "./globals.css";
import { Providers } from "./providers";

const description =
  "Open-source CDP-style lending vault on Arbitrum One: deposit ETH, borrow vUSD, priced by Chainlink. Contracts verified on Arbiscan; admin is a 2-of-3 Safe.";

export const metadata: Metadata = {
  title: "CollateralVault",
  description,
  applicationName: "CollateralVault",
  openGraph: { title: "CollateralVault", description, type: "website", siteName: "CollateralVault" },
  twitter: { card: "summary_large_image", title: "CollateralVault", description },
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body className="min-h-screen antialiased">
        <Providers>{children}</Providers>
      </body>
    </html>
  );
}
