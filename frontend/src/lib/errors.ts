import { BaseError, ContractFunctionRevertedError, UserRejectedRequestError } from "viem";

/** Plain-English messages for the custom errors the vault and its dependencies can revert with. */
const MESSAGES: Record<string, string> = {
  ZeroAmount: "Enter an amount greater than zero.",
  InsufficientCollateral: "That is more than your deposited collateral.",
  InvalidPrice: "The oracle returned an invalid price.",
  TransferFailed: "The ETH transfer to your address failed.",
  BorrowLimitExceeded: "This would exceed the 50% loan-to-value limit.",
  DebtCeilingExceeded: "The protocol's debt ceiling has been reached.",
  DebtBelowMinimum: "Debt must be either zero or at least 10 vUSD.",
  RepayExceedsDebt: "That is more than you owe.",
  InsufficientTreasuryVusd:
    "The treasury does not hold enough vUSD to cover your interest. Buy the missing vUSD in the Swap panel, then repay.",
  PositionHealthy: "This position is healthy (health factor ≥ 1) and cannot be liquidated.",
  CloseFactorExceeded: "At most 50% of a position's debt can be liquidated per transaction.",
  EnforcedPause: "The vault is paused: borrowing and withdrawing collateral that backs debt are disabled.",
  StalePrice: "The Chainlink price is stale. Please try again shortly.",
  SequencerDown: "The Arbitrum sequencer is down, so prices cannot be trusted right now.",
  GracePeriodNotOver: "The Arbitrum sequencer restarted recently; prices are paused for one hour.",
  SequencerStatusUnknown: "The sequencer status is unknown.",
  ERC20InsufficientBalance: "Not enough tokens in your wallet.",
  ERC20InsufficientAllowance: "The approval is lower than the amount. Approve the exact amount first.",
  // PSM
  InsufficientReserve: "The PSM does not have enough reserves for this swap right now.",
  DailyLimitExceeded: "The PSM has reached its daily limit for buying vUSD. Try a smaller amount or tomorrow.",
  DirectionPaused: "This swap direction is paused in the PSM.",
  SlippageExceeded: "The PSM's fee changed before your swap, so it was stopped. Review the new amount and try again.",
  // Staking vault
  ZeroShares: "Amount too small to receive any svUSD.",
  ERC4626ExceededMaxDeposit: "Deposits are paused or this amount is above the vault's limit.",
  ERC4626ExceededMaxWithdraw: "That is more than your stake is worth.",
  ERC4626ExceededMaxRedeem: "That is more svUSD than you hold.",
  ReentrancyGuardReentrantCall: "Reentrant call blocked.",
};

/** Turns a wagmi/viem error into a short, user-facing message. */
export function describeError(error: unknown): string {
  if (!error) return "";
  if (error instanceof BaseError) {
    if (error.walk((e) => e instanceof UserRejectedRequestError)) return "Transaction rejected in your wallet.";
    const revert = error.walk((e) => e instanceof ContractFunctionRevertedError);
    if (revert instanceof ContractFunctionRevertedError) {
      const name = revert.data?.errorName;
      if (name && MESSAGES[name]) return MESSAGES[name];
      if (name) return `The contract reverted with ${name}.`;
    }
    return error.shortMessage;
  }
  return error instanceof Error ? error.message : String(error);
}
