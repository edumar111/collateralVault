// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPriceOracle} from "./IPriceOracle.sol";
import {VaultUSD} from "./VaultUSD.sol";

/// @title CollateralVault
/// @notice CDP-style lending vault (a simplified MakerDAO/Liquity).
/// Users deposit ETH as collateral and borrow vUSD, a stablecoin minted by
/// this vault. If the collateral value drops too far relative to the debt,
/// anyone can repay part of the debt and seize ETH at a discount (liquidation).
/// Debt grows with a stability fee (annual interest) tracked by a global
/// rate index, as in MakerDAO, Aave and Compound.
/// @dev All USD amounts and prices use 18 decimals (WAD); the rate index uses 27 (RAY).
/// Rounding always favors the protocol: collateral values and limits round down,
/// debts round up.
///
/// Admin powers are deliberately narrow: the owner (a Safe multisig in production) can
/// only tune the debt ceiling and stability fee within hard caps, set the guardian, and
/// pause/unpause. It can never change the oracle or move user funds. While paused, users
/// can still deposit (to defend a position) and repay, liquidations still run, and debt-free
/// collateral can always be withdrawn, so pausing can never trap funds.
contract CollateralVault is Ownable2Step, Pausable, ReentrancyGuardTransient {
    using Math for uint256;

    uint256 private constant WAD = 1e18;
    uint256 private constant RAY = 1e27;
    uint256 private constant BPS = 10_000;
    uint256 private constant SECONDS_PER_YEAR = 365 days;

    // ---------- Risk parameters (basis points: 10_000 = 100%) ----------

    /// @notice Max debt as a share of collateral value when borrowing or withdrawing.
    uint256 public constant LTV_BPS = 5_000; // 50%
    /// @notice Below this debt/collateral ratio a position becomes liquidatable.
    uint256 public constant LIQUIDATION_THRESHOLD_BPS = 6_500; // 65%
    /// @notice Extra collateral the liquidator receives on top of the debt repaid.
    uint256 public constant LIQUIDATION_BONUS_BPS = 500; // 5%
    /// @notice Max share of a position's debt that can be repaid in one liquidation.
    uint256 public constant CLOSE_FACTOR_BPS = 5_000; // 50%
    /// @notice Smallest non-zero debt a position may hold, so no dust is left unliquidatable.
    uint256 public constant MIN_DEBT = 10e18; // 10 vUSD
    /// @notice Leftover debt (in wei of vUSD) that is forgiven when a position is closed.
    /// Debts round up and minted vUSD rounds down, so the whole vUSD supply can be a few wei
    /// short of total debt. Larger shortfalls (accrued interest) are covered by the treasury
    /// in exchange for collateral: see repay().
    uint256 public constant ROUNDING_TOLERANCE = 1_000; // 1e-15 vUSD
    /// @notice Hard cap on what the owner can set as debt ceiling.
    uint256 public constant MAX_DEBT_CEILING = 10_000_000e18;
    /// @notice Hard cap on the annual stability fee the owner can set.
    uint256 public constant MAX_STABILITY_FEE_BPS = 2_000; // 20%

    IPriceOracle public immutable oracle;
    VaultUSD public immutable stablecoin;
    /// @notice Receives the vUSD minted as interest.
    address public immutable treasury;

    // Storage is packed so values read together share a slot (one cold SLOAD instead of
    // several). Every narrowing write goes through SafeCast, so nothing truncates silently.

    // --- Slot: interest state, read together on every debt operation ---
    /// @notice Grows with interest: debt = normalizedDebt * rateIndex / RAY. Starts at 1.0 (RAY).
    /// @dev uint128 holds up to ~3.4e38, i.e. ~3.4e11x growth: ~150 years at the 20% max fee.
    uint128 public rateIndex;
    /// @notice Timestamp of the last rateIndex update.
    uint64 public lastAccrual;
    /// @notice Annual interest rate charged on debt, in basis points (<= MAX_STABILITY_FEE_BPS).
    uint16 public stabilityFeeBps;

    // --- Slot: debt totals, read together on every borrow ---
    /// @notice Max total vUSD debt (including accrued interest) that can be outstanding.
    uint128 public debtCeiling;
    /// @notice Sum of all users' normalized debt (bounded by the debt ceiling, far below 2^128).
    uint128 public totalNormalizedDebt;

    /// @notice Can pause (not unpause) in an emergency, faster than the multisig owner.
    address public guardian;

    mapping(address => uint256) public collateralOf; // ETH deposited by each user (wei)
    mapping(address => uint256) public normalizedDebtOf; // debt divided by rateIndex at borrow time

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event ShortfallCoveredByTreasury(address indexed user, uint256 vusdFromTreasury, uint256 ethToTreasury);
    event Liquidated(address indexed user, address indexed liquidator, uint256 debtCovered, uint256 collateralSeized);
    event DebtCeilingUpdated(uint256 oldCeiling, uint256 newCeiling);
    event StabilityFeeUpdated(uint256 oldFeeBps, uint256 newFeeBps);
    event InterestAccrued(uint256 newRateIndex, uint256 interest);
    event GuardianUpdated(address indexed oldGuardian, address indexed newGuardian);

    error ZeroAmount();
    error InvalidAddress();
    error InsufficientCollateral();
    error InvalidPrice();
    error TransferFailed();
    error BorrowLimitExceeded();
    error DebtCeilingExceeded();
    error DebtBelowMinimum();
    error RepayExceedsDebt();
    error InsufficientTreasuryVusd();
    error PositionHealthy();
    error CloseFactorExceeded();
    error InvalidDebtCeiling();
    error InvalidStabilityFee();
    error NotOwnerOrGuardian();
    error RenounceDisabled();

    /// @param oracleAddress Address of a deployed IPriceOracle
    /// @param initialDebtCeiling Initial max total debt (WAD), at most MAX_DEBT_CEILING
    /// @param initialStabilityFeeBps Initial annual interest in basis points (200 = 2%)
    /// @param treasuryAddress Receives the interest
    constructor(
        address oracleAddress,
        uint256 initialDebtCeiling,
        uint256 initialStabilityFeeBps,
        address treasuryAddress
    ) Ownable(msg.sender) {
        if (oracleAddress == address(0) || treasuryAddress == address(0)) {
            revert InvalidAddress();
        }
        oracle = IPriceOracle(oracleAddress);
        treasury = treasuryAddress;
        stablecoin = new VaultUSD();
        rateIndex = SafeCast.toUint128(RAY);
        lastAccrual = SafeCast.toUint64(block.timestamp);
        _setDebtCeiling(initialDebtCeiling);
        _setStabilityFee(initialStabilityFeeBps);
    }

    // ---------------------------------------------------------------------
    // User actions
    // ---------------------------------------------------------------------

    /// @notice Deposits ETH as collateral.
    /// @dev Allowed while paused: liquidations keep running during a pause, so users must be
    /// able to add collateral to defend their positions. Depositing only adds collateral.
    function deposit() external payable nonReentrant {
        if (msg.value == 0) revert ZeroAmount();
        collateralOf[msg.sender] += msg.value;
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Withdraws ETH collateral. With open debt, the position must stay within the LTV.
    /// @dev Users without debt can withdraw even if the oracle reverts or the vault is paused.
    function withdraw(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        uint256 collateral = collateralOf[msg.sender];
        if (collateral < amount) revert InsufficientCollateral();

        uint256 remaining = collateral - amount;
        uint256 debt = debtOf(msg.sender);
        if (debt != 0) {
            _requireNotPaused();
            if (debt > _maxBorrow(remaining, getEthPrice())) revert BorrowLimitExceeded();
        }

        // Checks-effects-interactions: update state before sending ETH.
        collateralOf[msg.sender] = remaining;
        emit Withdrawn(msg.sender, amount);
        _sendEthToCaller(amount);
    }

    /// @notice Borrows vUSD against the caller's collateral.
    function borrow(uint256 amount) external nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        (uint256 index, uint256 interest) = _accrue();

        // Round the normalized amount up so the recorded debt is never less than `amount`.
        uint256 normalized = amount.mulDiv(RAY, index, Math.Rounding.Ceil);
        uint256 newNormalized = normalizedDebtOf[msg.sender] + normalized;
        uint256 newDebt = _toDebt(newNormalized, index);
        if (newDebt < MIN_DEBT) revert DebtBelowMinimum();
        if (_toDebt(totalNormalizedDebt + normalized, index) > debtCeiling) revert DebtCeilingExceeded();
        if (newDebt > _maxBorrow(collateralOf[msg.sender], getEthPrice())) revert BorrowLimitExceeded();

        normalizedDebtOf[msg.sender] = newNormalized;
        totalNormalizedDebt = SafeCast.toUint128(totalNormalizedDebt + normalized);
        emit Borrowed(msg.sender, amount);
        _mintInterest(interest);
        stablecoin.mint(msg.sender, amount);
    }

    /// @notice Repays the caller's debt by burning their vUSD.
    /// @param amount vUSD to repay, or type(uint256).max to repay all of it
    /// @dev Works while paused, so debt can always be repaid. A partial repay, or a full one
    /// fully covered by the caller's vUSD, does not use the oracle.
    ///
    /// Closing with type(uint256).max: interest is minted to the treasury, so borrowers hold less
    /// vUSD than they owe unless they buy more, and the protocol's last borrower could never close
    /// (interest accrued since the last accrual is minted to the treasury inside this very call).
    /// So when the caller is short, the missing vUSD is burned from the treasury's interest and
    /// the treasury is paid the same value in ETH from the caller's collateral, at the oracle
    /// price, rounded up in the treasury's favour (credited to collateralOf[treasury]). Interest
    /// is always paid in full and every vUSD stays backed. Reverts if the treasury does not hold
    /// enough vUSD (it has spent or sold it: the caller must then buy vUSD on a market). A
    /// shortfall of at most ROUNDING_TOLERANCE wei is forgiven instead.
    function repay(uint256 amount) external nonReentrant {
        (uint256 index, uint256 interest) = _accrue();
        uint256 debt = debtOf(msg.sender);
        uint256 fromTreasury = 0; // vUSD burned from the treasury to cover the caller's shortfall
        uint256 ethToTreasury = 0; // collateral moved to the treasury in exchange
        if (amount == type(uint256).max) {
            uint256 balance = stablecoin.balanceOf(msg.sender);
            amount = balance < debt ? balance : debt;
            if (debt - amount > ROUNDING_TOLERANCE) {
                (fromTreasury, ethToTreasury) = _treasuryCover(debt - amount, interest);
            }
        }
        uint256 paid = amount + fromTreasury;
        // slither-disable-next-line incorrect-equality
        if (paid == 0) revert ZeroAmount();
        if (amount > debt) revert RepayExceedsDebt();

        _reduceDebt(msg.sender, paid, debt, index);
        if (ethToTreasury != 0) {
            collateralOf[msg.sender] -= ethToTreasury;
            collateralOf[treasury] += ethToTreasury;
            emit ShortfallCoveredByTreasury(msg.sender, fromTreasury, ethToTreasury);
        }
        emit Repaid(msg.sender, paid);
        _mintInterest(interest);
        if (amount != 0) stablecoin.burn(msg.sender, amount);
        if (fromTreasury != 0) stablecoin.burn(treasury, fromTreasury);
    }

    /// @notice Repays part of an unhealthy position's debt and seizes its ETH with a bonus.
    /// @param user Owner of the position to liquidate (health factor < 1)
    /// @param debtToCover vUSD the caller burns to reduce `user`'s debt
    /// @dev At most CLOSE_FACTOR_BPS of the debt can be covered per call, except for
    /// positions under 2 * MIN_DEBT, which can be closed fully. If the collateral is
    /// worth less than the debt plus bonus, the liquidator receives all of it and the
    /// rest of the debt stays unbacked (bad debt): a known limitation of this design.
    /// Works while paused, so unhealthy positions do not keep accumulating bad debt.
    function liquidate(address user, uint256 debtToCover) external nonReentrant {
        if (debtToCover == 0) revert ZeroAmount();
        (uint256 index, uint256 interest) = _accrue();
        uint256 debt = debtOf(user);
        uint256 collateral = collateralOf[user];
        uint256 price = getEthPrice();
        if (_healthFactor(collateral, debt, price) >= WAD) revert PositionHealthy();

        uint256 maxCover = debt < 2 * MIN_DEBT ? debt : debt.mulDiv(CLOSE_FACTOR_BPS, BPS);
        if (debtToCover > maxCover) revert CloseFactorExceeded();

        // ETH equal to the debt covered plus the bonus, capped at the user's collateral.
        uint256 seized = debtToCover.mulDiv((BPS + LIQUIDATION_BONUS_BPS) * WAD, BPS * price);
        if (seized > collateral) seized = collateral;

        _reduceDebt(user, debtToCover, debt, index);
        collateralOf[user] = collateral - seized;
        emit Liquidated(user, msg.sender, debtToCover, seized);

        _mintInterest(interest);
        stablecoin.burn(msg.sender, debtToCover);
        _sendEthToCaller(seized);
    }

    // ---------------------------------------------------------------------
    // Admin
    // ---------------------------------------------------------------------

    /// @notice Updates the debt ceiling. Setting it below totalDebt only blocks new borrowing.
    function setDebtCeiling(uint256 newCeiling) external onlyOwner {
        _setDebtCeiling(newCeiling);
    }

    /// @notice Pauses deposits, borrowing and withdrawals of collateral that backs debt.
    /// Callable by the owner or the guardian.
    function pause() external {
        if (msg.sender != owner() && msg.sender != guardian) revert NotOwnerOrGuardian();
        _pause();
    }

    /// @notice Unpauses. Only the owner, so a compromised guardian cannot undo a pause.
    function unpause() external onlyOwner {
        _unpause();
    }

    /// @notice Sets the guardian, or address(0) to remove it.
    // address(0) is allowed on purpose: it removes the guardian.
    // slither-disable-start missing-zero-check
    // forge-lint: disable-next-line(missing-zero-check)
    function setGuardian(address newGuardian) external onlyOwner {
        address oldGuardian = guardian;
        guardian = newGuardian;
        emit GuardianUpdated(oldGuardian, newGuardian);
    }

    // slither-disable-end missing-zero-check

    /// @notice Disabled: without an owner the vault could never be unpaused or tuned.
    function renounceOwnership() public view override onlyOwner {
        revert RenounceDisabled();
    }

    /// @notice Updates the annual stability fee. Interest up to now accrues at the old rate.
    function setStabilityFee(uint256 newFeeBps) external onlyOwner {
        (, uint256 interest) = _accrue();
        _setStabilityFee(newFeeBps);
        _mintInterest(interest);
    }

    // ---------------------------------------------------------------------
    // Interest
    // ---------------------------------------------------------------------

    /// @notice Brings rateIndex up to date and mints the new interest to the treasury.
    /// @dev Every function that changes debt does the same internally; anyone may call it.
    /// @return index The updated rate index (RAY)
    function accrue() external returns (uint256 index) {
        uint256 interest;
        (index, interest) = _accrue();
        _mintInterest(interest);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice Latest ETH/USD price (WAD) from the oracle.
    /// @dev The oracle validates freshness and L2 sequencer status and reverts if the
    /// price must not be used; that revert bubbles up. This only rejects a zero price.
    function getEthPrice() public view returns (uint256) {
        // The timestamp is already validated by the oracle.
        // slither-disable-start unused-return
        // forge-lint: disable-next-line(unused-return)
        (uint256 price,) = oracle.getLatestPrice();
        // slither-disable-end unused-return
        if (price == 0) revert InvalidPrice();
        return price;
    }

    /// @notice Current debt of a user including accrued interest (WAD, rounded up).
    function debtOf(address user) public view returns (uint256) {
        return _toDebt(normalizedDebtOf[user], _currentIndex());
    }

    /// @notice Total debt of all users including accrued interest (WAD).
    function totalDebt() external view returns (uint256) {
        return _toDebt(totalNormalizedDebt, _currentIndex());
    }

    /// @notice USD value (WAD) of a user's collateral.
    function collateralValueUsd(address user) external view returns (uint256) {
        return _collateralValue(collateralOf[user], getEthPrice());
    }

    /// @notice Max total debt (WAD) the user's collateral supports under the LTV.
    function maxBorrowUsd(address user) public view returns (uint256) {
        return _maxBorrow(collateralOf[user], getEthPrice());
    }

    /// @notice How much more vUSD the user can borrow right now (ignoring the debt ceiling).
    function availableToBorrow(address user) external view returns (uint256) {
        uint256 maxDebt = maxBorrowUsd(user);
        uint256 debt = debtOf(user);
        return maxDebt > debt ? maxDebt - debt : 0;
    }

    /// @notice Health factor (WAD). Below 1e18 the position can be liquidated.
    /// Returns type(uint256).max when the user has no debt.
    function healthFactor(address user) external view returns (uint256) {
        uint256 debt = debtOf(user);
        // slither-disable-next-line incorrect-equality
        if (debt == 0) return type(uint256).max;
        return _healthFactor(collateralOf[user], debt, getEthPrice());
    }

    // ---------------------------------------------------------------------
    // Internal
    // ---------------------------------------------------------------------

    /// @dev Updates rateIndex to now and returns the interest earned since the last update.
    /// The caller mints that interest after its own state changes (checks-effects-interactions).
    /// Interest is linear within each period and compounds across periods.
    function _accrue() private returns (uint256 index, uint256 interest) {
        uint256 oldIndex = rateIndex;
        // slither-disable-start incorrect-equality
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp == lastAccrual) return (oldIndex, 0);
        // slither-disable-end incorrect-equality

        index = _currentIndex();
        rateIndex = SafeCast.toUint128(index);
        lastAccrual = SafeCast.toUint64(block.timestamp);

        // Rounded down while debts round up, so vUSD supply never exceeds total debt.
        interest = uint256(totalNormalizedDebt).mulDiv(index - oldIndex, RAY);
        emit InterestAccrued(index, interest);
    }

    function _mintInterest(uint256 interest) private {
        if (interest != 0) stablecoin.mint(treasury, interest);
    }

    /// @dev How much of `shortfall` the treasury's vUSD covers and the ETH it is paid for it.
    /// `pendingInterest` is accrued but not yet minted: repay() mints it to the treasury
    /// before burning, so it counts as available. Up to ROUNDING_TOLERANCE may stay uncovered.
    function _treasuryCover(uint256 shortfall, uint256 pendingInterest)
        private
        view
        returns (uint256 fromTreasury, uint256 ethToTreasury)
    {
        uint256 available = stablecoin.balanceOf(treasury) + pendingInterest;
        fromTreasury = shortfall < available ? shortfall : available;
        if (shortfall - fromTreasury > ROUNDING_TOLERANCE) revert InsufficientTreasuryVusd();
        ethToTreasury = fromTreasury.mulDiv(WAD, getEthPrice(), Math.Rounding.Ceil);
        if (ethToTreasury > collateralOf[msg.sender]) revert InsufficientCollateral();
    }

    /// @dev rateIndex as it would be after accrue() now: index * (1 + fee * elapsed / year).
    function _currentIndex() private view returns (uint256) {
        uint256 elapsed = block.timestamp - lastAccrual;
        // Interest is per second; a few seconds of timestamp drift changes it negligibly.
        // slither-disable-start incorrect-equality
        // forge-lint: disable-next-line(block-timestamp)
        if (elapsed == 0 || stabilityFeeBps == 0) return rateIndex;
        // slither-disable-end incorrect-equality
        uint256 growth = RAY + RAY.mulDiv(stabilityFeeBps * elapsed, BPS * SECONDS_PER_YEAR);
        return uint256(rateIndex).mulDiv(growth, RAY);
    }

    function _toDebt(uint256 normalized, uint256 index) private pure returns (uint256) {
        return normalized.mulDiv(index, RAY, Math.Rounding.Ceil);
    }

    /// @dev Lowers `user`'s debt by `amount` (<= `debt`). Paying the whole debt clears it
    /// exactly; partial payments round the normalized reduction down. If at most
    /// ROUNDING_TOLERANCE wei would remain, the position is closed and that dust forgiven.
    function _reduceDebt(address user, uint256 amount, uint256 debt, uint256 index) private {
        uint256 normalized = normalizedDebtOf[user];
        // slither-disable-next-line incorrect-equality
        uint256 reduction = amount == debt ? normalized : amount.mulDiv(RAY, index);
        uint256 remainingNormalized = normalized - reduction;

        uint256 remainingDebt = _toDebt(remainingNormalized, index);
        if (remainingDebt <= ROUNDING_TOLERANCE) {
            // Close the position: forgive rounding dust the vUSD supply cannot cover.
            reduction = normalized;
            remainingNormalized = 0;
        } else if (remainingDebt < MIN_DEBT) {
            revert DebtBelowMinimum();
        }

        normalizedDebtOf[user] = remainingNormalized;
        totalNormalizedDebt -= SafeCast.toUint128(reduction);
    }

    function _collateralValue(uint256 collateral, uint256 price) private pure returns (uint256) {
        return collateral.mulDiv(price, WAD);
    }

    function _maxBorrow(uint256 collateral, uint256 price) private pure returns (uint256) {
        return _collateralValue(collateral, price).mulDiv(LTV_BPS, BPS);
    }

    function _healthFactor(uint256 collateral, uint256 debt, uint256 price) private pure returns (uint256) {
        // slither-disable-next-line incorrect-equality
        if (debt == 0) return type(uint256).max;
        return _collateralValue(collateral, price).mulDiv(LIQUIDATION_THRESHOLD_BPS * WAD, BPS * debt);
    }

    function _setDebtCeiling(uint256 newCeiling) private {
        if (newCeiling > MAX_DEBT_CEILING) revert InvalidDebtCeiling();
        uint256 oldCeiling = debtCeiling;
        debtCeiling = SafeCast.toUint128(newCeiling);
        // Only flagged because the constructor deploys VaultUSD first; that call cannot reenter.
        // forge-lint: disable-next-line(reentrancy-events)
        emit DebtCeilingUpdated(oldCeiling, newCeiling);
    }

    /// @dev `to` is always msg.sender (withdrawer or liquidator), never an arbitrary address.
    function _setStabilityFee(uint256 newFeeBps) private {
        if (newFeeBps > MAX_STABILITY_FEE_BPS) revert InvalidStabilityFee();
        uint256 oldFeeBps = stabilityFeeBps;
        stabilityFeeBps = SafeCast.toUint16(newFeeBps);
        // Only flagged because the constructor deploys VaultUSD first; that call cannot reenter.
        // forge-lint: disable-next-line(reentrancy-events)
        emit StabilityFeeUpdated(oldFeeBps, newFeeBps);
    }

    /// @dev Pays only msg.sender (the withdrawer or liquidator), never an arbitrary address.
    /// Amounts come only from the caller's own collateral or the collateral seized in a valid
    /// liquidation; Slither flags any value transfer it cannot bound statically.
    function _sendEthToCaller(uint256 amount) private {
        // slither-disable-next-line arbitrary-send-eth
        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
