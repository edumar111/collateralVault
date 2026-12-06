export function Disclaimer() {
  return (
    <div className="rounded-lg border border-warning-line bg-warning-surface p-4 text-sm text-warning">
      <strong className="font-semibold">Unaudited demo on Arbitrum One mainnet.</strong> This protocol
      uses real ETH. Its contracts have been extensively tested but not externally audited, and total
      borrowing is capped at 1,000 vUSD. Only deposit what you can afford to lose.
    </div>
  );
}
