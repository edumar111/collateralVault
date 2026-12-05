// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IUniswapV3Factory {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address);
}

interface IUniswapV3Pool {
    function slot0()
        external
        view
        returns (
            uint160 sqrtPriceX96,
            int24 tick,
            uint16 observationIndex,
            uint16 observationCardinality,
            uint16 observationCardinalityNext,
            uint8 feeProtocol,
            bool unlocked
        );
    function liquidity() external view returns (uint128);
}

interface INonfungiblePositionManager {
    struct MintParams {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }

    function createAndInitializePoolIfNecessary(address token0, address token1, uint24 fee, uint160 sqrtPriceX96)
        external
        payable
        returns (address pool);
    function mint(MintParams calldata params)
        external
        payable
        returns (uint256 tokenId, uint128 liquidity, uint256 amount0, uint256 amount1);
}

/// @notice Creates the vUSD/USDC Uniswap v3 pool on Arbitrum One at 1 USDC per vUSD and adds
/// liquidity concentrated between ~0.995 and ~1.005 from the --sender account.
///
/// Environment:
///   VUSD_AMOUNT - whole vUSD to deposit (required)
///   USDC_AMOUNT - whole USDC to deposit (required)
///
/// Usage:
///   VUSD_AMOUNT=10 USDC_AMOUNT=10 forge script script/CreatePool.s.sol --rpc-url arbitrum \
///     --sender <wallet>                                         # simulate
///   ... --account <wallet> --sender <wallet> --broadcast         # execute
contract CreatePool is Script {
    using SafeERC20 for IERC20;

    address public constant VUSD = 0xA07E235ed334e7ac3B1B1950496A6A45b68f780f; // 18 decimals
    address public constant USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831; // native USDC, 6 decimals
    IUniswapV3Factory public constant FACTORY = IUniswapV3Factory(0x1F98431c8aD98523631AE4a59f267346ea31F984);
    INonfungiblePositionManager public constant POSITIONS =
        INonfungiblePositionManager(0xC36442b4a4522E871399CD717aBDD847Ab11FE88);

    /// @dev 0.01% fee tier (tick spacing 1): the standard tier for stablecoin pairs.
    uint24 public constant FEE = 100;

    // vUSD (0xA07E...) sorts before USDC (0xaf88...), so token0 = vUSD and token1 = USDC.
    // Uniswap prices token1 per token0 in raw units: 1 USDC per vUSD = 1e6 / 1e18 = 1e-12.
    /// @dev sqrt(1e-12) * 2^96 = 2^96 / 1e6.
    uint160 public constant SQRT_PRICE_1_TO_1 = 79_228_162_514_264_337_593_543;
    /// @dev log_1.0001(0.995e-12) = -276,374.15 and log_1.0001(1.005e-12) = -276,274.15.
    int24 public constant TICK_LOWER = -276_374;
    int24 public constant TICK_UPPER = -276_274;

    struct Result {
        address pool;
        uint256 tokenId;
        uint128 liquidity;
        uint256 vusdUsed;
        uint256 usdcUsed;
    }

    function run() external returns (Result memory) {
        return create(msg.sender, vm.envUint("VUSD_AMOUNT") * 1e18, vm.envUint("USDC_AMOUNT") * 1e6);
    }

    /// @notice Public so fork tests can call it without pranks (amounts in base units).
    function create(address lp, uint256 vusdAmount, uint256 usdcAmount) public returns (Result memory r) {
        require(block.chainid == 42161, "CreatePool: Arbitrum One only");
        require(IERC20(VUSD).balanceOf(lp) >= vusdAmount, "CreatePool: not enough vUSD");
        require(IERC20(USDC).balanceOf(lp) >= usdcAmount, "CreatePool: not enough USDC");

        vm.startBroadcast(lp);
        r.pool = POSITIONS.createAndInitializePoolIfNecessary(VUSD, USDC, FEE, SQRT_PRICE_1_TO_1);
        // Anyone can create the pool first at a wrong price. Refuse to add liquidity unless the
        // pool trades within 0.1% of 1:1, or the deposit could be arbitraged away.
        _checkPrice(r.pool);

        // Exact approvals only, spent in full or reset below.
        IERC20(VUSD).forceApprove(address(POSITIONS), vusdAmount);
        IERC20(USDC).forceApprove(address(POSITIONS), usdcAmount);
        (r.tokenId, r.liquidity, r.vusdUsed, r.usdcUsed) = POSITIONS.mint(
            INonfungiblePositionManager.MintParams({
                token0: VUSD,
                token1: USDC,
                fee: FEE,
                tickLower: TICK_LOWER,
                tickUpper: TICK_UPPER,
                amount0Desired: vusdAmount,
                amount1Desired: usdcAmount,
                amount0Min: vusdAmount * 90 / 100,
                amount1Min: usdcAmount * 90 / 100,
                recipient: lp,
                deadline: block.timestamp + 15 minutes
            })
        );
        IERC20(VUSD).forceApprove(address(POSITIONS), 0);
        IERC20(USDC).forceApprove(address(POSITIONS), 0);
        vm.stopBroadcast();

        console.log("Pool (vUSD/USDC 0.01%):", r.pool);
        console.log("Position NFT id:       ", r.tokenId);
        console.log("vUSD deposited (wei):  ", r.vusdUsed);
        console.log("USDC deposited (units):", r.usdcUsed);
    }

    function _checkPrice(address pool) internal view {
        (uint160 sqrtPriceX96,,,,,,) = IUniswapV3Pool(pool).slot0();
        // sqrt(0.999) ~ 0.9995 and sqrt(1.001) ~ 1.0005
        require(
            sqrtPriceX96 >= uint256(SQRT_PRICE_1_TO_1) * 9995 / 10_000
                && sqrtPriceX96 <= uint256(SQRT_PRICE_1_TO_1) * 10_005 / 10_000,
            "CreatePool: pool price is not ~1:1"
        );
    }
}
