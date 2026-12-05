// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {CreatePool, IUniswapV3Pool, INonfungiblePositionManager} from "../../script/CreatePool.s.sol";

interface ISwapRouter02 {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256);
}

interface IERC721 {
    function ownerOf(uint256 tokenId) external view returns (address);
}

/// @notice Rehearses the vUSD/USDC pool on an Arbitrum One fork with the real Uniswap v3
/// contracts, the real vUSD and native USDC. Skipped unless ARBITRUM_RPC_URL is set.
contract UniswapPoolForkTest is Test {
    address internal constant VUSD = 0xA07E235ed334e7ac3B1B1950496A6A45b68f780f;
    address internal constant USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
    ISwapRouter02 internal constant ROUTER = ISwapRouter02(0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45);

    CreatePool internal script;
    address internal lp = makeAddr("lp");
    address internal trader = makeAddr("trader");

    function setUp() public {
        string memory rpc = vm.envOr("ARBITRUM_RPC_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);
        script = new CreatePool();
        deal(VUSD, lp, 10e18);
        deal(USDC, lp, 10e6);
    }

    function _swap(address tokenIn, address tokenOut, uint256 amountIn) internal returns (uint256 out) {
        vm.startPrank(trader);
        IERC20(tokenIn).approve(address(ROUTER), amountIn);
        out = ROUTER.exactInputSingle(
            ISwapRouter02.ExactInputSingleParams({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: 100,
                recipient: trader,
                amountIn: amountIn,
                amountOutMinimum: 0,
                sqrtPriceLimitX96: 0
            })
        );
        vm.stopPrank();
    }

    function test_Fork_CreatesPoolAtOneToOne() public {
        CreatePool.Result memory r = script.create(lp, 10e18, 10e6);

        (uint160 sqrtPriceX96, int24 tick,,,,,) = IUniswapV3Pool(r.pool).slot0();
        assertEq(sqrtPriceX96, script.SQRT_PRICE_1_TO_1());
        assertEq(tick, -276_325); // floor(log_1.0001(1e-12))
        assertGt(IUniswapV3Pool(r.pool).liquidity(), 0);
        // Starting at 1:1 in a symmetric range, both sides go in almost entirely.
        assertApproxEqRel(r.vusdUsed, 10e18, 0.01e18);
        assertApproxEqRel(r.usdcUsed, 10e6, 0.01e18);
        assertEq(IERC721(address(script.POSITIONS())).ownerOf(r.tokenId), lp);
        // No approvals left behind.
        assertEq(IERC20(VUSD).allowance(lp, address(script.POSITIONS())), 0);
        assertEq(IERC20(USDC).allowance(lp, address(script.POSITIONS())), 0);
    }

    function test_Fork_SwapsCloseToOneToOne() public {
        script.create(lp, 10e18, 10e6);

        // A borrower sells 2 vUSD for USDC...
        deal(VUSD, trader, 2e18);
        uint256 usdcOut = _swap(VUSD, USDC, 2e18);
        assertGe(usdcOut, 1.99e6); // < 0.5% total cost (0.01% fee + price impact)

        // ...and a staker buys vUSD with USDC.
        deal(USDC, trader, 2e6);
        uint256 vusdOut = _swap(USDC, VUSD, 2e6);
        assertGe(vusdOut, 1.99e18);
    }

    function test_Fork_RefusesAPoolInitializedAtAWrongPrice() public {
        // An attacker creates the pool first at 2 USDC per vUSD.
        vm.prank(trader);
        script.POSITIONS()
            .createAndInitializePoolIfNecessary(
                VUSD, USDC, 100, uint160(uint256(script.SQRT_PRICE_1_TO_1()) * 14_142 / 10_000)
            );
        vm.expectRevert("CreatePool: pool price is not ~1:1");
        script.create(lp, 10e18, 10e6);
    }

    function test_Fork_RequiresFunds() public {
        vm.expectRevert("CreatePool: not enough USDC");
        script.create(lp, 10e18, 11e6);
    }
}
