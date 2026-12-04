// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPriceOracle} from "./IPriceOracle.sol";
import {VaultUSD} from "./VaultUSD.sol";

/// @title CollateralVault
/// @notice CDP-style lending vault (a simplified MakerDAO/Liquity).
/// Users deposit ETH as collateral and borrow vUSD, a stablecoin minted by
/// this vault. If the collateral value drops too far relative to the debt,
/// anyone can repay part of the debt and seize ETH at a discount (liquidation).
/// @dev All USD amounts and prices use 18 decimals (WAD). Rounding always
/// favors the protocol: collateral values and limits round down.
contract CollateralVault is Ownable2Step {
    using Math for uint256;

    uint256 private constant WAD = 1e18;
    uint256 private constant BPS = 10_000;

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
    /// @notice Hard cap on what the owner can set as debt ceiling.
    uint256 public constant MAX_DEBT_CEILING = 10_000_000e18;
    /// @notice Oracle prices older than this are rejected.
    uint256 public constant MAX_PRICE_AGE = 1 hours;

    IPriceOracle public immutable oracle;
    VaultUSD public immutable stablecoin;

    /// @notice Max total vUSD that can be outstanding.
    uint256 public debtCeiling;
    /// @notice Sum of all users' debt. Always equals the vUSD total supply.
    uint256 public totalDebt;

    mapping(address => uint256) public collateralOf; // ETH deposited by each user (wei)
    mapping(address => uint256) public debtOf; // vUSD owed by each user (WAD)

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Liquidated(address indexed user, address indexed liquidator, uint256 debtCovered, uint256 collateralSeized);
    event DebtCeilingUpdated(uint256 oldCeiling, uint256 newCeiling);

    error ZeroAmount();
    error InvalidAddress();
    error InsufficientCollateral();
    error StalePrice();
    error InvalidPrice();
    error TransferFailed();
    error BorrowLimitExceeded();
    error DebtCeilingExceeded();
    error DebtBelowMinimum();
    error RepayExceedsDebt();
    error PositionHealthy();
    error CloseFactorExceeded();
    error InvalidDebtCeiling();

    /// @param oracleAddress Address of a deployed IPriceOracle
    /// @param initialDebtCeiling Initial max total debt (WAD), at most MAX_DEBT_CEILING
    constructor(address oracleAddress, uint256 initialDebtCeiling) Ownable(msg.sender) {
        if (oracleAddress == address(0)) revert InvalidAddress();
        oracle = IPriceOracle(oracleAddress);
        stablecoin = new VaultUSD();
        _setDebtCeiling(initialDebtCeiling);
    }

    // ---------------------------------------------------------------------
    // User actions
    // ---------------------------------------------------------------------

    /// @notice Deposits ETH as collateral.
    function deposit() external payable {
        if (msg.value == 0) revert ZeroAmount();
        collateralOf[msg.sender] += msg.value;
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Withdraws ETH collateral. With open debt, the position must stay within the LTV.
    /// @dev Users without debt can withdraw even if the oracle is stale or down.
    function withdraw(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        uint256 collateral = collateralOf[msg.sender];
        if (collateral < amount) revert InsufficientCollateral();

        uint256 remaining = collateral - amount;
        uint256 debt = debtOf[msg.sender];
        if (debt != 0 && debt > _maxBorrow(remaining, getEthPrice())) revert BorrowLimitExceeded();

        // Checks-effects-interactions: update state before sending ETH.
        collateralOf[msg.sender] = remaining;
        emit Withdrawn(msg.sender, amount);
        _sendEth(msg.sender, amount);
    }

    /// @notice Borrows vUSD against the caller's collateral.
    function borrow(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        uint256 newDebt = debtOf[msg.sender] + amount;
        if (newDebt < MIN_DEBT) revert DebtBelowMinimum();
        if (totalDebt + amount > debtCeiling) revert DebtCeilingExceeded();
        if (newDebt > _maxBorrow(collateralOf[msg.sender], getEthPrice())) revert BorrowLimitExceeded();

        debtOf[msg.sender] = newDebt;
        totalDebt += amount;
        emit Borrowed(msg.sender, amount);
        stablecoin.mint(msg.sender, amount);
    }

    /// @notice Repays the caller's debt by burning their vUSD.
    /// @param amount vUSD to repay, or type(uint256).max to repay all of it
    /// @dev Does not use the oracle, so debt can be repaid even if the oracle is down.
    function repay(uint256 amount) external {
        uint256 debt = debtOf[msg.sender];
        if (amount == type(uint256).max) amount = debt;
        if (amount == 0) revert ZeroAmount();
        if (amount > debt) revert RepayExceedsDebt();

        uint256 remaining = debt - amount;
        if (remaining != 0 && remaining < MIN_DEBT) revert DebtBelowMinimum();

        debtOf[msg.sender] = remaining;
        totalDebt -= amount;
        emit Repaid(msg.sender, amount);
        stablecoin.burn(msg.sender, amount);
    }

    /// @notice Repays part of an unhealthy position's debt and seizes its ETH with a bonus.
    /// @param user Owner of the position to liquidate (health factor < 1)
    /// @param debtToCover vUSD the caller burns to reduce `user`'s debt
    /// @dev At most CLOSE_FACTOR_BPS of the debt can be covered per call, except for
    /// positions under 2 * MIN_DEBT, which can be closed fully. If the collateral is
    /// worth less than the debt plus bonus, the liquidator receives all of it and the
    /// rest of the debt stays unbacked (bad debt): a known limitation of this design.
    function liquidate(address user, uint256 debtToCover) external {
        if (debtToCover == 0) revert ZeroAmount();
        uint256 debt = debtOf[user];
        uint256 collateral = collateralOf[user];
        uint256 price = getEthPrice();
        if (_healthFactor(collateral, debt, price) >= WAD) revert PositionHealthy();

        uint256 maxCover = debt < 2 * MIN_DEBT ? debt : debt.mulDiv(CLOSE_FACTOR_BPS, BPS);
        if (debtToCover > maxCover) revert CloseFactorExceeded();
        uint256 remainingDebt = debt - debtToCover;
        if (remainingDebt != 0 && remainingDebt < MIN_DEBT) revert DebtBelowMinimum();

        // ETH equal to the debt covered plus the bonus, capped at the user's collateral.
        uint256 seized = debtToCover.mulDiv((BPS + LIQUIDATION_BONUS_BPS) * WAD, BPS * price);
        if (seized > collateral) seized = collateral;

        debtOf[user] = remainingDebt;
        totalDebt -= debtToCover;
        collateralOf[user] = collateral - seized;
        emit Liquidated(user, msg.sender, debtToCover, seized);

        stablecoin.burn(msg.sender, debtToCover);
        _sendEth(msg.sender, seized);
    }

    // ---------------------------------------------------------------------
    // Admin
    // ---------------------------------------------------------------------

    /// @notice Updates the debt ceiling. Setting it below totalDebt only blocks new borrowing.
    function setDebtCeiling(uint256 newCeiling) external onlyOwner {
        _setDebtCeiling(newCeiling);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice Latest ETH/USD price (WAD) from the oracle, rejecting stale or zero prices.
    function getEthPrice() public view returns (uint256) {
        (uint256 price, uint256 timestamp) = oracle.getLatestPrice();
        if (price == 0) revert InvalidPrice();
        // Staleness check over minutes/hours: sequencer timestamp drift is irrelevant at this scale.
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp - timestamp > MAX_PRICE_AGE) revert StalePrice();
        return price;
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
        uint256 debt = debtOf[user];
        return maxDebt > debt ? maxDebt - debt : 0;
    }

    /// @notice Health factor (WAD). Below 1e18 the position can be liquidated.
    /// Returns type(uint256).max when the user has no debt.
    function healthFactor(address user) external view returns (uint256) {
        uint256 debt = debtOf[user];
        if (debt == 0) return type(uint256).max;
        return _healthFactor(collateralOf[user], debt, getEthPrice());
    }

    // ---------------------------------------------------------------------
    // Internal
    // ---------------------------------------------------------------------

    function _collateralValue(uint256 collateral, uint256 price) private pure returns (uint256) {
        return collateral.mulDiv(price, WAD);
    }

    function _maxBorrow(uint256 collateral, uint256 price) private pure returns (uint256) {
        return _collateralValue(collateral, price).mulDiv(LTV_BPS, BPS);
    }

    function _healthFactor(uint256 collateral, uint256 debt, uint256 price) private pure returns (uint256) {
        if (debt == 0) return type(uint256).max;
        return _collateralValue(collateral, price).mulDiv(LIQUIDATION_THRESHOLD_BPS * WAD, BPS * debt);
    }

    function _setDebtCeiling(uint256 newCeiling) private {
        if (newCeiling > MAX_DEBT_CEILING) revert InvalidDebtCeiling();
        // Only flagged because the constructor deploys VaultUSD first; that call cannot reenter.
        // forge-lint: disable-next-line(reentrancy-events)
        emit DebtCeilingUpdated(debtCeiling, newCeiling);
        debtCeiling = newCeiling;
    }

    /// @dev `to` is always msg.sender (withdrawer or liquidator), never an arbitrary address.
    function _sendEth(address to, uint256 amount) private {
        // forge-lint: disable-next-line(arbitrary-send-eth)
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
