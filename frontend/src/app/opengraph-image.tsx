import { ImageResponse } from "next/og";

export const alt = "CollateralVault: borrow vUSD against ETH on Arbitrum One";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

/** Link preview image, generated at build time. */
export default function OpengraphImage() {
  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "center",
          padding: 80,
          background: "#09090b",
          color: "#e4e4e7",
          fontFamily: "sans-serif",
        }}
      >
        <div style={{ fontSize: 72, fontWeight: 700, color: "#fafafa" }}>CollateralVault</div>
        <div style={{ fontSize: 36, marginTop: 20, color: "#a1a1aa" }}>
          Deposit ETH, borrow vUSD. Priced by Chainlink on Arbitrum One.
        </div>
        <div style={{ display: "flex", gap: 16, marginTop: 48, fontSize: 26 }}>
          {["Open source", "Verified on Arbiscan", "2-of-3 Safe admin", "Unaudited demo"].map((t) => (
            <div key={t} style={{ border: "2px solid #34d399", color: "#34d399", borderRadius: 999, padding: "8px 22px" }}>
              {t}
            </div>
          ))}
        </div>
      </div>
    ),
    size,
  );
}
