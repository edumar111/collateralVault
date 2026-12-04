export function Disclaimer() {
  return (
    <div className="rounded-xl border border-amber-500/40 bg-amber-500/10 p-4 text-sm text-amber-200">
      <strong className="font-semibold">Unaudited demo on Arbitrum One mainnet.</strong> This protocol
      uses real ETH. Its contracts have been extensively tested but not externally audited, and total
      borrowing is capped at 1,000 vUSD. Only deposit what you can afford to lose.
    </div>
  );
}
